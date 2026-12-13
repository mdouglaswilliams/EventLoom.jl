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

include("Statistics.jl")
include("History.jl")

"""
    Variable{T}(value; data = :accumulate, history = false, stats = true)
    Variable{T}(; data = :accumulate, history = false, stats = true)
    Variable(value; ...)

A variable automatically maintains the history and statistics of its value over
time. `Variable(value)` takes `T` from the value; without a value, the variable
starts at `zero(T)`.

`data` is `:accumulate` for time-weighted data (e.g. a queue length), `:tally`
for one observation per assignment (the initial value counts as one), or
`:none`.

A variable follows the clock of the current simulation: the one running when
it is created or last used. Its time-weighted data counts from its creation
time, and reading `history` or `stats` brings them up to that simulation's
time, also after the simulation has ended. A variable that has not yet been
used in a simulation reports the data it has.

A variable used in several simulations, one after another, gathers the data of
all of them: each adds its own time, counted from its start. To keep their
statistics apart, create a new variable for each.
"""
mutable struct Variable{T<:Real}
    value::T
    prev_update::Float64
    history::Union{History{T}, Nothing}
    stats::Union{Stats{T}, Nothing}
    sim::Union{Simulation, Nothing}   # the simulation whose clock it follows
    function Variable{T}(value::T;
                         data=:accumulate,
                         history=false,
                         stats=true) where {T<:Real}
        sim = current_simulation()
        start = isnothing(sim) ? 0.0 : sim.time
        if data == :none
            return new(value, start, nothing, nothing, sim)
        elseif data == :tally
            return new(value, start,
                       history ? TalliedHistory{T}(value) : nothing,
                       stats ? TalliedStats{T}(value) : nothing, sim)
        elseif data == :accumulate
            return new(value, start,
                       history ? AccumulatedHistory{T}(value) : nothing,
                       stats ? AccumulatedStats{T}(value) : nothing, sim)
        else
            throw(ArgumentError("expected :none, :tally, or :accumulate, got $data"))
        end
    end
    function Variable{T}(;
                         data=:accumulate,
                         history=false,
                         stats=true) where {T<:Real}
        sim = current_simulation()
        start = isnothing(sim) ? 0.0 : sim.time
        if data == :none
            return new(zero(T), start, nothing, nothing, sim)
        elseif data == :tally
            return new(zero(T), start,
                       history ? TalliedHistory{T}() : nothing,
                       stats ? TalliedStats{T}() : nothing, sim)
        elseif data == :accumulate
            return new(zero(T), start,
                       history ? AccumulatedHistory{T}() : nothing,
                       stats ? AccumulatedStats{T}() : nothing, sim)
        else
            throw(ArgumentError("expected :none, :tally, or :accumulate, got $data"))
        end
    end
end

Variable(value::T; kwargs...) where {T<:Real} = Variable{T}(value; kwargs...)

"""
    _clock(var::Variable)

Return the time of the simulation `var` follows, or `nothing` if it has not
been used in a simulation. A running simulation becomes the one it follows.
"""
function _clock(var::Variable)
    sim = current_simulation()
    old = getfield(var, :sim)
    if isnothing(sim)
        sim = old
    elseif sim !== old
        isnothing(old) || _switch!(var, old, sim)
        setfield!(var, :sim, sim)
    end
    return isnothing(sim) ? nothing : sim.time
end

"""
    _switch!(var::Variable, old::Simulation, sim::Simulation)

Move `var` from the clock of `old` to that of `sim`: record its value up to the
time of `old`, and set the time its data in `sim` counts from. That is

- where it left off, if it has been used in `sim` before, as when a nested
  simulation ends;
- the start of `sim`, if `sim` began after `old`, as in a second run;
- now, if `sim` began first, as when an outer simulation reads a variable of a
  nested one.
"""
function _switch!(var::Variable, old::Simulation, sim::Simulation)
    _record!(var, old.time)
    isnothing(old.left) && (old.left = IdDict{Any, Float64}())
    old.left[var] = old.time
    start = sim.started > old.started ? 0.0 : sim.time
    if !isnothing(sim.left)
        start = get(sim.left, var, start)
    end
    setfield!(var, :prev_update, start)
    return nothing
end

"""
    _sync!(var::Variable)

Bring the time-weighted history and statistics of `var` up to the time of the
simulation it follows, by recording its current value for the time since its
last update.
"""
function _sync!(var::Variable)
    now = _clock(var)
    isnothing(now) || _record!(var, now)
    return nothing
end

"Record the value of `var` for the time from its last update to `now`."
function _record!(var::Variable, now::Float64)
    duration = now - getfield(var, :prev_update)
    if duration > 0.0
        value = getfield(var, :value)
        history = getfield(var, :history)
        stats = getfield(var, :stats)
        if isa(history, AccumulatedHistory)
            update!(history, value, duration)
        end
        if isa(stats, AccumulatedStats)
            update!(stats, value, duration)
        end
        setfield!(var, :prev_update, now)
    end
    return nothing
end

function Base.getproperty(var::Variable{T}, name::Symbol) where T<:Real
    # If they just want the value or the previous update time, return it.
    if name == :value || name == :prev_update
        return getfield(var, name)
    end
    # Otherwise, synchronize the variable and return the requested field.
    if name == :history || name == :stats
        _sync!(var)
        return getfield(var, name)
    end
    throw(ArgumentError("expected a Variable field, given $name"))
end

"""
Set the value of a variable, recording it in the variable's history and
statistics. The value is converted to the variable's type `T`, so every
assignment is recorded (an `InexactError` is thrown if it can't be converted
exactly). Only `value` can be set.
"""
function Base.setproperty!(var::Variable{T}, name::Symbol, value) where T<:Real
    if name!= :value
        throw(ArgumentError("expected Variable field :value, given $name"))
    end
    value = convert(T, value)
    # Synchronize the variable
    _sync!(var)
    history = getfield(var, :history)
    stats = getfield(var, :stats)
    # Update the variable's value
    setfield!(var, :value, value)
    if isa(history, AccumulatedHistory)
        update!(history, var.value, 0.0)
    end
    if isa(history, TalliedHistory)
        update!(history, var.value)
    end
    if isa(stats, AccumulatedStats)
        update!(stats, var.value, 0.0)
    end
    if isa(stats, TalliedStats)
        update!(stats, var.value)
    end
    return nothing
end

"""
    increment!(var::Variable, x)

Add `x` to the value of `var`, as `var.value += x` does, and return the new
value.
"""
increment!(var::Variable, x) = var.value += x

"""
    decrement!(var::Variable, x)

Subtract `x` from the value of `var`, as `var.value -= x` does, and return the
new value.
"""
decrement!(var::Variable, x) = var.value -= x

"""
    print_stats(var::Variable; title = "Statistics")

Print the statistics of `var` under `title`: `min`, `max`, `n`, `mean`,
`variance` and `stddev`. For time-weighted data, `n` is the time covered.
Prints nothing if `var` keeps no statistics.
"""
function print_stats(var::Variable;
                     title::String="Statistics")
    stats = var.stats
    if !isnothing(stats)
        print_stats(stats, title=title)
    end
    return nothing
end

function plot_history(var::Variable;
                      file::Union{String, Nothing}=nothing,
                      title="History")
    history = var.history
    isnothing(history) &&
        throw(ArgumentError("the variable keeps no history to plot: create " *
                            "it with history = true"))
    plot_history(history, file=file, title=title)
    return nothing
end

