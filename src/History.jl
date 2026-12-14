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

abstract type History{T<:Real} end

# Accumulated History

"""
    AccumulatedHistory{T<:Real} <: History{T}

Accumulates history of values over time. A value that was replaced at once, and
so lasted no time, isn't kept. Only the last one, the current value, can have a
duration of 0.

# Fields
- `data::Array{T,1}` - the value data
- `durations::Array{Float64,1}` - the duration data
"""
mutable struct AccumulatedHistory{T<:Real} <: History{T}
    data::Array{T,1}
    durations::Array{Float64,1}
    AccumulatedHistory{T}(x::T) where {T<:Real} =
        new([x], [0.0])
    AccumulatedHistory{T}() where {T<:Real} =
        new([zero(T)], [0.0])
end

"Update an accumulated history with a new value and duration."
function update!(hist::AccumulatedHistory{T}, x::T, t::Float64) where {T<:Real}
    if t < 0.0
        throw(ArgumentError("weight t cannot be negative, given $t"))
    end
    if x != hist.data[end] && hist.durations[end] == 0.0
        # The last value lasted no time, so this one replaces it
        if length(hist.data) == 1
            hist.data[1] = x
        else
            pop!(hist.data)
            pop!(hist.durations)
        end
    end
    if x == hist.data[end]
        hist.durations[end] += t
    else
        push!(hist.data, x)
        push!(hist.durations, t)
    end
    return nothing
end

# Tallied History

"""
    TalliedHistory{T<:Real} <: History{T}

Tallies history of values.

# Fields
- `data::Array{T,1}` - the value data
"""
mutable struct TalliedHistory{T<:Real} <: History{T}
    data::Array{T,1}
    function TalliedHistory{T}(x::T) where {T<:Real}
        hist = new(Array{T,1}(undef,0))
        push!(hist.data, x)
        return hist
    end
    TalliedHistory{T}() where {T<:Real} =
        new(Array{T,1}(undef,0))
end

"Update a tallied history with a new value."
function update!(hist::TalliedHistory{T}, x::T) where {T<:Real}
    push!(hist.data, x)
    return nothing
end

# Plotting

"""
    plot_history(hist::History; file = nothing, title = ...)
    plot_history(var::Variable; file = nothing, title = "History")

Display a plot of a history, and save it to `file` if one is given. An
accumulated history is drawn as a step plot of value against time; a tallied
history as a histogram, with a bar per value for integers, unless they are spread
over more than 1000 values.

Throws an `ArgumentError` for a variable that keeps no history (create it with
`history = true`) and for a tallied history with no values yet.

Plotting needs Plots.jl: run `using Plots` alongside `using EventLoom`, which
loads EventLoom's plotting extension (ext/EventLoomPlotsExt.jl).
"""
function plot_history end

# Without Plots.jl loaded, explain how to enable plotting. The extension adds
# methods for the concrete history types, which take precedence over this one.
plot_history(::History; kwargs...) =
    error("plot_history needs Plots.jl: run `using Plots` to load " *
          "EventLoom's plotting support")
