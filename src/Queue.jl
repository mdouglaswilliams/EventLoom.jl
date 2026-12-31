#  _____                 _   _                             _ _   |  Events and processes
# | ____|_   _____ _ __ | |_| |    ___   ___  _ __ ___    (_) |  |  woven together
# |  _| \ \ / / _ \ '_ \| __| |   / _ \ / _ \| '_ ` _ \   | | |  |
# | |___ \ V /  __/ | | | |_| |__| (_) | (_) | | | | | |_ | | |  |  M. Douglas Williams
# |_____| \_/ \___|_| |_|\__|_____\___/ \___/|_| |_| |_(_)/ |_|  |  and other contributors
#                                                       |__/     |
#
# A discrete-event and continuous simulation engine and language in Julia.
#
# Licensed under the MIT License. See LICENSE.md file in the project root for full license
# information.

import Base: length, isempty, first, last

abstract type AbstractQueue{T<:Any} end

# Abstract Queue Operations

length(queue::AbstractQueue) = length(queue.data)
isempty(queue::AbstractQueue) = length(queue.data) == 0

# first is the next item dequeue! takes, and last the one it takes last
first(queue::AbstractQueue) = queue.data[1]
last(queue::AbstractQueue) = queue.data[end]

# Looping over a queue gives its items, the next one out first
Base.iterate(queue::AbstractQueue, state...) = iterate(queue.data, state...)
Base.eltype(::Type{<:AbstractQueue{T}}) where {T<:Any} = T

"Add an item to the queue (the same as [`enqueue!`](@ref))."
add!(queue::AbstractQueue, item; kwargs...) = enqueue!(queue, item; kwargs...)

# An item of another type is converted, as for a Vector{T}. Each type of queue has
# its own method for an item of type T
enqueue!(queue::AbstractQueue{T}, item; kwargs...) where {T<:Any} =
    enqueue!(queue, convert(T, item)::T; kwargs...)

"""
    remove!(queue, item)

Remove an item from anywhere in the queue. Throws an `ArgumentError`, leaving
the queue unchanged, if the item is not in the queue.

It looks for `item` itself, with `===`, and not for another object that is equal to
it, so it removes the right one of two customers with the same data. Numbers and
strings are the same item if they have the same value. If the item is in the queue
more than once, the next one out is removed.
"""
remove!(queue::AbstractQueue{T}, item) where {T<:Any} =
    remove!(queue, convert(T, item)::T)
function remove!(queue::AbstractQueue{T}, item::T) where {T<:Any}
    ndx = findfirst(x -> x === item, queue.data)
    isnothing(ndx) &&
        throw(ArgumentError("item $item is not in the queue"))
    deleteat!(queue.data, ndx)
    decrement!(queue.n, 1)
    return queue
end

reset_stats!(queue::AbstractQueue) = (reset_stats!(queue.n); queue)

# Queue (equivalent to a FifoQueue)

"""
    Queue{T}(; history = true)
    Queue(; history = true)

A first-in, first-out queue of items of type `T` (`Any` by default):
[`dequeue!`](@ref) takes the item that has been in the queue longest. Also
called `FifoQueue`.

`length`, `isempty`, `first` (the next item out), `last`, `in` and `for` loops work
as for other collections, with the next item out first. Don't change the queue while
looping over it: loop over `collect(queue)` instead. [`remove!`](@ref) takes an item
from anywhere in the queue.

# Fields
- `n::Variable{Int64}`: the number of items in the queue, with statistics
  weighted by time and, if `history` is true, a history for
  [`plot_history`](@ref). Pass `history = false` to save memory in long runs.
- `data::Vector{T}`: the items, the next one out first
"""
mutable struct Queue{T<:Any} <: AbstractQueue{T}
    n::Variable{Int64}
    data::Vector{T}
    Queue{T}(; history::Bool = true) where {T<:Any} =
        new(Variable{Int64}(0, history=history),
        Vector{T}(undef,0))
end

Queue(; history::Bool = true) = Queue{Any}(; history)

"Add an item to the end of the queue, and return the queue."
function enqueue!(queue::Queue{T}, item::T) where {T<:Any}
    increment!(queue.n, 1)
    push!(queue.data, item)
    return queue
end

"""
    dequeue!(queue)

Remove the next item from the queue and return it: the oldest from a
[`Queue`](@ref), the newest from a [`LifoQueue`](@ref), the one with the
highest priority from a [`PriorityQueue`](@ref). Throws an
`ArgumentError`, leaving the queue unchanged, if the queue is empty.
"""
function dequeue!(queue::Queue{T})::T where {T<:Any}
    item = popfirst!(queue.data)    # Throws first if the queue is empty
    decrement!(queue.n, 1)
    return item
end

"""
    FifoQueue{T}(; history = true)

Another name for [`Queue`](@ref), a first-in, first-out queue.
"""
const FifoQueue = Queue

# LifoQueue

"""
    LifoQueue{T}(; history = true)
    LifoQueue(; history = true)

A last-in, first-out queue (a stack) of items of type `T` (`Any` by default):
[`dequeue!`](@ref) takes the item added most recently. Otherwise it works like
[`Queue`](@ref), and `first` is again the next item out.
"""
mutable struct LifoQueue{T<:Any} <: AbstractQueue{T}
    n::Variable{Int64}
    data::Vector{T}               # the items, the next one out (the newest) first
    LifoQueue{T}(; history::Bool = true) where {T<:Any} =
        new(Variable{Int64}(0, history=history),
        Vector{T}(undef,0))
end

LifoQueue(; history::Bool = true) = LifoQueue{Any}(; history)

"Add an item to the front of the queue, and return the queue."
function enqueue!(queue::LifoQueue{T}, item::T) where {T<:Any}
    increment!(queue.n, 1)
    pushfirst!(queue.data, item)
    return queue
end

"""
Remove the most recently added item from the queue and return it. Throws an
`ArgumentError`, leaving the queue unchanged, if the queue is empty.
"""
function dequeue!(queue::LifoQueue{T})::T where {T<:Any}
    item = popfirst!(queue.data)    # Throws first if the queue is empty
    decrement!(queue.n, 1)
    return item
end

# PriorityQueue

"""
    PriorityQueue{T}(; history = true)
    PriorityQueue(; history = true)

A queue of items of type `T` (`Any` by default), each with a priority:
[`dequeue!`](@ref) takes the item with the highest priority, and the one that
has been in the queue longest among equal priorities, as a [`Resource`](@ref)
does with waiting processes. Otherwise it works like [`Queue`](@ref), and
`first` is again the next item out.

# Example
```julia
using EventLoom: PriorityQueue, enqueue!, dequeue!

queue = PriorityQueue{String}()
enqueue!(queue, "Bob")                     # priority 0
enqueue!(queue, "Cy"; priority = 1)
dequeue!(queue)                            # "Cy"
```
"""
mutable struct PriorityQueue{T<:Any} <: AbstractQueue{T}
    n::Variable{Int64}
    data::Vector{T}               # the items, the next one out first
    priorities::Vector{Float64}   # the priority of each item in data
    PriorityQueue{T}(; history::Bool = true) where {T<:Any} =
        new(Variable{Int64}(0, history=history),
        Vector{T}(undef,0), Float64[])
end

PriorityQueue(; history::Bool = true) = PriorityQueue{Any}(; history)

"""
    enqueue!(queue::PriorityQueue, item; priority = 0)

Add an item to the queue, behind those with the same or a higher priority, and
return the queue. Throws an `ArgumentError` if `priority` is NaN.
"""
function enqueue!(queue::PriorityQueue{T}, item::T;
                  priority::Real = 0) where {T<:Any}
    isnan(priority) && throw(ArgumentError("the priority can't be NaN"))
    priority = Float64(priority) + 0.0      # so -0.0 sorts the same as 0.0
    ndx = searchsortedlast(queue.priorities, priority; rev=true) + 1
    increment!(queue.n, 1)
    insert!(queue.data, ndx, item)
    insert!(queue.priorities, ndx, priority)
    return queue
end

function dequeue!(queue::PriorityQueue{T})::T where {T<:Any}
    item = popfirst!(queue.data)    # Throws first if the queue is empty
    popfirst!(queue.priorities)
    decrement!(queue.n, 1)
    return item
end

function remove!(queue::PriorityQueue{T}, item::T) where {T<:Any}
    ndx = findfirst(x -> x === item, queue.data)
    isnothing(ndx) &&
        throw(ArgumentError("item $item is not in the queue"))
    deleteat!(queue.data, ndx)
    deleteat!(queue.priorities, ndx)
    decrement!(queue.n, 1)
    return queue
end
