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

include("Statistics.jl")
include("History.jl")

"""
    Variable{T}(value; data = :accumulate, history = false, stats = true,
                continuous = false)
    Variable{T}(; data = :accumulate, history = false, stats = true,
                continuous = false)
    Variable(value; ...)

A variable automatically maintains the history and statistics of its value over
time. `Variable(value)` takes `T` from the value, and `Variable{T}(value)` converts
the value to `T`. Without a value, the variable starts at `zero(T)`.

Read the value with `v[]` and set it with `v[] = x`, which records it; `v[] += x`
works too. `v.value` is the same as `v[]`.

`data` is `:accumulate` for time-weighted data (e.g. a queue length), `:tally`
for one observation per assignment (the initial value counts as one), or
`:none`. A time-weighted value that is replaced at once, and so lasts no time,
isn't counted.

`continuous = true` makes a variable whose value the integrator changes by a
differential equation. It belongs to the process that creates it, so it can only
be made within a process. It is a `Variable{Float64}`: `Variable(value)` converts
the value, and any other `T` is an `ArgumentError`, as is `data` other than
`:accumulate`. Its derivative is set with `v.dt = x`, only in the body of
`@work_continuously`, and can't be read.

The object that `v.stats` or `v.history` gives is brought up to date only when the
variable is next set, or its `stats` or `history` is read again. So read it when
you need it, rather than keeping it from earlier.

A variable follows the clock of the current simulation: the one running when
it is created or last used. Its time-weighted data counts from its creation
time, and reading `history` or `stats` brings them up to that simulation's
time, also after the simulation has ended. A variable that has not yet been
used in a simulation reports the data it has.

A variable used in several simulations, one after another, gathers the data of
all of them: each adds its own time, counted from its start. In nested simulations, read
`v.stats` in the outer one before the inner one uses the variable, if it was made
outside both. Otherwise the outer one's time before that isn't counted. To keep their
statistics apart, create a new variable for each.
"""
mutable struct Variable{T<:Real}
    value::T
    prev_update::Float64
    history::Union{History{T}, Nothing}
    stats::Union{Stats{T}, Nothing}
    sim::Union{Simulation, Nothing}   # the simulation whose clock it follows
    index::Int   # its place in the state vector, or 0 when it isn't integrated
    owner::Any   # the Process of a continuous variable, or else nothing
    function Variable{T}(value::T;
                         data=:accumulate,
                         history=false,
                         stats=true,
                         continuous::Bool=false) where {T<:Real}
        continuous && _check_continuous(T, data)
        sim = current_simulation()
        start = isnothing(sim) ? 0.0 : sim.time
        if data == :none
            var = new(value, start, nothing, nothing, sim, 0, nothing)
        elseif data == :tally
            var = new(value, start,
                      history ? TalliedHistory{T}(value) : nothing,
                      stats ? TalliedStats{T}(value) : nothing, sim, 0, nothing)
        elseif data == :accumulate
            var = new(value, start,
                      history ? AccumulatedHistory{T}(value) : nothing,
                      stats ? AccumulatedStats{T}(value) : nothing, sim, 0, nothing)
        else
            throw(ArgumentError("expected :none, :tally, or :accumulate, got $data"))
        end
        continuous && _own!(var)
        return var
    end
    function Variable{T}(;
                         data=:accumulate,
                         history=false,
                         stats=true,
                         continuous::Bool=false) where {T<:Real}
        continuous && _check_continuous(T, data)
        sim = current_simulation()
        start = isnothing(sim) ? 0.0 : sim.time
        if data == :none
            var = new(zero(T), start, nothing, nothing, sim, 0, nothing)
        elseif data == :tally
            var = new(zero(T), start,
                      history ? TalliedHistory{T}() : nothing,
                      stats ? TalliedStats{T}() : nothing, sim, 0, nothing)
        elseif data == :accumulate
            var = new(zero(T), start,
                      history ? AccumulatedHistory{T}() : nothing,
                      stats ? AccumulatedStats{T}() : nothing, sim, 0, nothing)
        else
            throw(ArgumentError("expected :none, :tally, or :accumulate, got $data"))
        end
        continuous && _own!(var)
        return var
    end
end

# A continuous variable is a Float64, whatever the type of its first value
Variable(value::T; continuous::Bool=false, kwargs...) where {T<:Real} =
    continuous ? Variable{Float64}(value; continuous=true, kwargs...) :
                 Variable{T}(value; kwargs...)

# A first value of another type is converted, as later ones are; a continuous
# variable of the wrong type is refused before the value is converted
function Variable{T}(value::Real; continuous::Bool=false, data=:accumulate,
                     kwargs...) where {T<:Real}
    continuous && _check_continuous(T, data)
    return Variable{T}(convert(T, value); continuous, data, kwargs...)
end

# Only the value, read without recording it: a variable refers to its simulation,
# with everything scheduled there
Base.show(io::IO, var::Variable) =
    print(io, typeof(var), "(", getfield(var, :value), ")")

"""
    Var

A shorter name for [`Variable`](@ref): `Var(0)` is `Variable(0)`, and
`Var{Float64}()` is `Variable{Float64}()`.
"""
const Var = Variable

"""
    _clock(var::Variable)

Return the time of the simulation `var` follows, or `nothing` if it has not
been used in a simulation. A running simulation becomes the one it follows.

Also return `nothing`, changing nothing, while the simulation is at a trial time
of the integrator, so that reading `stats` or `history` there records nothing.
"""
function _clock(var::Variable)
    sim = current_simulation()
    old = getfield(var, :sim)
    if isnothing(sim)
        sim = old
    elseif _at_trial_time(sim)
        return nothing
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
    # Used internally, by the integrator
    if name == :index || name == :owner
        return getfield(var, name)
    end
    # Otherwise, synchronize the variable and return the requested field.
    if name == :history || name == :stats
        _sync!(var)
        return getfield(var, name)
    end
    name == :dt && throw(ArgumentError("a derivative can't be read: dt can only be set"))
    throw(ArgumentError("expected a Variable field, given $name"))
end

"""
Set the value of a variable, recording it in the variable's history and
statistics. The value is converted to the variable's type `T`, so every
assignment is recorded (an `InexactError` is thrown if it can't be converted
exactly). Only `value` can be set, and `dt`, the derivative of a continuous
variable, in the body of `@work_continuously`.
"""
function Base.setproperty!(var::Variable{T}, name::Symbol, value) where T<:Real
    name == :dt && return _set_derivative!(var, value)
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

# v[] reads the value and v[] = x sets and records it, as for a Ref
Base.getindex(var::Variable) = var.value
Base.setindex!(var::Variable, value) = (var.value = value; var)

"""
    increment!(var::Variable, x)

Add `x` to the value of `var`, as `var[] += x` does, and return the new value.
"""
increment!(var::Variable, x) = var.value += x

"""
    decrement!(var::Variable, x)

Subtract `x` from the value of `var`, as `var[] -= x` does, and return the new
value.
"""
decrement!(var::Variable, x) = var.value -= x

# The same kind of statistics or history, with no data yet. A time-weighted one
# starts from the current value.
_fresh(::Nothing, _) = nothing
_fresh(::AccumulatedStats{T}, value::T) where {T<:Real} = AccumulatedStats{T}(value)
_fresh(::TalliedStats{T}, ::T) where {T<:Real} = TalliedStats{T}()
_fresh(::AccumulatedHistory{T}, value::T) where {T<:Real} = AccumulatedHistory{T}(value)
_fresh(::TalliedHistory{T}, ::T) where {T<:Real} = TalliedHistory{T}()

"""
    reset_stats!(var::Variable)
    reset_stats!(resource::Resource)
    reset_stats!(stats::ActivityStats)
    reset_stats!(stats::ProcessStats)
    reset_stats!(queue)

Start the statistics and history again from now, for example at the end of a
warm-up period, so the results leave out how the model started. Call it from
an event or process, or between two calls of [`start_simulation`](@ref).
Return the argument.

The value of a variable doesn't change. Time-weighted data counts from now,
with the current value, and tallied data starts with no observations. A plot
of the new history starts at time 0.

For a [`Resource`](@ref), an [`ActivityStats`](@ref) or a
[`ProcessStats`](@ref), all its variables are reset, and for a queue, such as
`EventLoom.Queue`, its length `n`. Units in use, activities in progress,
processes in the system, and those waiting stay as they are. Each of them later
records its full wait or time in the system, including the part before the
reset.

The `stats` and `history` read before the reset keep their data, so the
statistics of the warm-up period can be saved first.
"""
function reset_stats!(var::Variable)
    _sync!(var)                          # so the new data counts from now
    value = getfield(var, :value)
    setfield!(var, :stats, _fresh(getfield(var, :stats), value))
    setfield!(var, :history, _fresh(getfield(var, :history), value))
    return var
end

"""
    print_stats(var::Variable; title = "Statistics")

Print the statistics of `var` under `title`: `min`, `max`, `n`, `mean`,
`variance` and `stddev`. For time-weighted data, `n` is the time covered.
Prints nothing if `var` keeps no statistics.
"""
function print_stats(var::Variable;
                     title::AbstractString="Statistics")
    stats = var.stats
    if !isnothing(stats)
        print_stats(stats, title=title)
    end
    return nothing
end

function history_data(var::Variable)
    history = var.history
    isnothing(history) &&
        throw(ArgumentError("the variable keeps no history: create it with " *
                            "history = true"))
    return history_data(history)
end

function plot_history(var::Variable;
                      file::Union{AbstractString, Nothing}=nothing,
                      title="History")
    history = var.history
    isnothing(history) &&
        throw(ArgumentError("the variable keeps no history to plot: create " *
                            "it with history = true"))
    plot_history(history, file=file, title=title)
    return nothing
end

