#  _____                 _   _                             _ _   |  Events and processes
# | ____|_   _____ _ __ | |_| |    ___   ___  _ __ ___    (_) |  |  woven together
# |  _| \ \ / / _ \ '_ \| __| |   / _ \ / _ \| '_ ` _ \   | | |  |
# | |___ \ V /  __/ | | | |_| |__| (_) | (_) | | | | | |_ | | |  |  M. Douglas Williams
# |_____| \_/ \___|_| |_|\__|_____\___/ \___/|_| |_| |_(_)/ |_|  |  and other contributors
#                                                       |__/     |
#
# A discrete-event simulation engine and language in Julia.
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

"Add an item to the queue (the same as [`enqueue!`](@ref))."
add!(queue::AbstractQueue{T}, item::T) where {T<:Any} =
    enqueue!(queue, item)

"""
    remove!(queue, item)

Remove an item from anywhere in the queue. Throws an `ArgumentError`, leaving
the queue unchanged, if the item is not in the queue.
"""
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

`length`, `isempty`, `first` (the next item out) and `last` work as for other
collections, and [`remove!`](@ref) takes an item from anywhere in the queue.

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
[`Queue`](@ref), the newest from a [`LifoQueue`](@ref). Throws an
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
