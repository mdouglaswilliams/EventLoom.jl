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

abstract type Stats{T<:Real} end

# The statistics are kept with Welford's method, as a running mean and a running
# sum of squared deviations from it (weighted by time for accumulated
# statistics). Unlike sums of values and of squares, this stays accurate for
# large values with a small spread, and integer values are converted to Float64
# first, so they can't overflow.

# Accumulated Statistics

"""
    AccumulatedStats{T<:Real} <: Stats{T}

    AccumulatedStats()
    AccumulatedStats(value::T)

Accumulates statistics of values over time, each weighted by how long it lasts.

# Fields
- `min::T` - the minimum value observed (or zero(T))
- `max::T` - the maximum value observed (or zero(T))
- `n::Float64` - the weighted number of values (i.e., total time)
- `m::Float64` - the running (weighted) mean
- `m2::Float64` - the running weighted sum of squared deviations from the mean

`stats.mean`, `stats.variance`, `stats.stddev` and `stats.sum` are computed
from them.
"""
mutable struct AccumulatedStats{T<:Real} <: Stats{T}
    min::T
    max::T
    n::Float64
    m::Float64
    m2::Float64
    AccumulatedStats{T}() where {T<:Real} =
        new(zero(T), zero(T), 0.0, 0.0, 0.0)
    AccumulatedStats{T}(value::T) where {T<:Real} =
        new(value, value, 0.0, 0.0, 0.0)
end

"""
    _welford!(stats, x, w)

Add the value `x` with weight `w > 0` to the running mean and sum of squared
deviations of `stats` (West's weighted form of Welford's method).
"""
function _welford!(stats::Stats, x::Real, w::Float64)
    x = Float64(x)
    n = stats.n + w
    delta = x - stats.m
    m = stats.m + delta * (w / n)
    stats.m2 += w * delta * (x - m)
    stats.m = m
    stats.n = n
    return nothing
end

"Accumulate running statistics over a time."
function update!(stats::AccumulatedStats{T}, x::T, t::Float64) where {T<:Real}
    if t < 0.0
        throw(ArgumentError("weight t cannot be negative, got $t"))
    end
    # Until some time has passed, min and max follow the latest value
    if stats.n > 0.0
        stats.min = min(x, stats.min)
        stats.max = max(x, stats.max)
    else
        stats.min = x
        stats.max = x
    end
    t > 0.0 && _welford!(stats, x, t)
    return nothing
end

# Tallied Statistics

"""
    TalliedStats{T<:Real} <: Stats{T}

    TalliedStats()
    TalliedStats(value::T)

Tally statistics of values, each counted once.

# Fields
- `min::T` - the minimum value observed (or zero(T))
- `max::T` - the maximum value observed (or zero(T))
- `n::Int64` - the number of values
- `m::Float64` - the running mean
- `m2::Float64` - the running sum of squared deviations from the mean

`stats.mean`, `stats.variance`, `stats.stddev` and `stats.sum` are computed
from them.
"""
mutable struct TalliedStats{T<:Real} <: Stats{T}
    min::T
    max::T
    n::Int64
    m::Float64
    m2::Float64
    TalliedStats{T}() where {T<:Real} =
        new(zero(T), zero(T), 0, 0.0, 0.0)
    TalliedStats{T}(value::T) where {T<:Real} =
        new(value, value, 1, Float64(value), 0.0)
end

"Tally running statistics."
function update!(stats::TalliedStats{T}, x::T) where {T<:Real}
    if stats.n > 0
        stats.min = min(x, stats.min)
        stats.max = max(x, stats.max)
    else
        stats.min = x
        stats.max = x
    end
    _welford!(stats, x, 1.0)
    return nothing
end

"Set `stats` to the data in `saved`."
function _restore!(stats::TalliedStats{T}, saved::TalliedStats{T}) where {T<:Real}
    for name in fieldnames(TalliedStats)
        setfield!(stats, name, getfield(saved, name))
    end
    return stats
end

"Return a copy of `stats` that later updates don't change."
Base.copy(stats::TalliedStats{T}) where {T<:Real} =
    _restore!(TalliedStats{T}(), stats)

# Stats Operations

# With no data, the mean and variance are undefined: NaN
mean(stats::Stats) = stats.n > 0 ? getfield(stats, :m) : NaN
# The population variance, as before: the mean squared deviation. The clamp
# guards against rounding, though Welford's m2 is never negative in practice.
variance(stats::Stats) = max(getfield(stats, :m2) / stats.n, 0.0)
stddev(stats::Stats) = sqrt(variance(stats))

"Overloaded statistics properties for mean, variance, stddev and sum."
function Base.getproperty(stats::Stats, name::Symbol)
    if name === :mean
        return mean(stats)
    elseif name === :variance
        return variance(stats)
    elseif name === :stddev
        return stddev(stats)
    elseif name === :sum
        return getfield(stats, :n) * getfield(stats, :m)
    else # fallback to getfield
        return getfield(stats, name)
    end
end

"""
    print_stats(stats::Stats; title = "Statistics")

Print `stats` under `title`, as [`print_stats(::Variable)`](@ref) does. The
`format` keyword is accepted but not used yet.
"""
function print_stats(stats::Stats;
                     format="%f",
                     title="Statistics")
    println(title)
    println("     min = $(stats.min)")
    println("     max = $(stats.max)")
    println("       n = $(stats.n)")
    println("    mean = $(stats.mean)")
    println("variance = $(stats.variance)")
    println("  stddev = $(stats.stddev)")
    flush(stdout)
end
