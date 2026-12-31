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

# The state of continuous simulation: the variables that change by differential
# equations, and the processes working continuously on them.

"""
    Integration(process, derivative, condition)

A process that is working continuously: `derivative` sets the derivatives of its
variables, and it works until `condition` returns `true`, or for ever if `condition` is
`nothing`.

# Fields

- `process::Process`: the process
- `derivative::Function`: called with no arguments, it sets the derivatives with
  `v.dt = x`
- `condition::Union{Nothing, Function}`: called with no arguments, it returns `true`
  when the process should continue, or it is `nothing`
"""
struct Integration
    process::Process
    derivative::Function
    condition::Union{Nothing, Function}
end

"""
    _ContinuousFailure(exception, backtrace)

An exception that the derivative body or condition of a process working continuously
threw, with its backtrace. It is thrown in the process, in `@work_continuously`, and the
process then fails with a [`ProcessError`](@ref) holding the original exception.
"""
struct _ContinuousFailure <: Exception
    exception::Any
    backtrace::Any
end

function Base.showerror(io::IO, e::_ContinuousFailure)
    print(io, "in @work_continuously: ")
    showerror(io, e.exception, e.backtrace)
end

"A failure of `process`, thrown out of the integration to [`_advance!`](@ref)."
struct _Failing <: Exception
    process::Process
    failure::_ContinuousFailure
end

# Call the derivative body or the condition of `integration`: an exception that escapes
# is a failure of its process, except a stop of the simulation
function _derive(integration::Integration)
    try
        integration.derivative()
    catch e
        e isa StopSimulation && rethrow()
        _failing(integration, e)
    end
    return nothing
end

function _holds(integration::Integration)
    try
        return integration.condition()::Bool
    catch e
        e isa StopSimulation && rethrow()
        _failing(integration, e)
    end
end

@noinline _failing(integration::Integration, e) =
    throw(_Failing(integration.process, _ContinuousFailure(e, catch_backtrace())))

"""
    ContinuousState()

The continuous part of a [`Simulation`](@ref).

# Fields

- `active::Vector{Integration}`: the processes working continuously, in the order they
  started
- `owned::IdDict{Process, Vector{Variable{Float64}}}`: the continuous variables of each
  process, in the order it created them
- `vars::Vector{Variable{Float64}}`: the variables in the state vector, in index order
- `y::Vector{Float64}`: the state vector
- `dydt::Vector{Float64}`: its derivative
- `w::RKF45`: the integrator's tolerances and work buffers
- `h::Float64`: the current step size, at first 1e-6
- `step::Union{Nothing, Float64}`: the size of fixed steps, or `nothing` for adaptive ones
- `max_step::Float64`: the longest step
- `evaluating::Bool`: true while the derivatives are being evaluated, the only time they
  can be set
- `trial::Bool`: true while the simulation's time and the variables' values may be
  trial ones, so nothing is recorded
- `failures::IdDict{Process, _ContinuousFailure}`: the exceptions thrown by the
  derivative bodies or conditions of processes, to be thrown in them when they run
"""
mutable struct ContinuousState
    const active::Vector{Integration}
    const owned::IdDict{Process, Vector{Variable{Float64}}}
    const failures::IdDict{Process, _ContinuousFailure}
    const vars::Vector{Variable{Float64}}
    const y::Vector{Float64}
    const dydt::Vector{Float64}
    const w::RKF45
    h::Float64
    step::Union{Nothing, Float64}
    max_step::Float64
    evaluating::Bool
    trial::Bool

    ContinuousState() =
        new(Integration[], IdDict{Process, Vector{Variable{Float64}}}(),
            IdDict{Process, _ContinuousFailure}(), Variable{Float64}[], Float64[],
            Float64[], RKF45(0), 1e-6, nothing, Inf, false,
            false)
end

"Return the continuous state of `sim`, which is created on first use."
function _continuous(sim::Simulation)
    isnothing(sim.continuous) && (sim.continuous = ContinuousState())
    return sim.continuous::ContinuousState
end

"Return whether the time of `sim` may be a trial one of the integrator."
_at_trial_time(sim::Simulation) =
    !isnothing(sim.continuous) && (sim.continuous::ContinuousState).trial

"Return whether `var` is a continuous variable."
iscontinuous(var::Variable) = !isnothing(getfield(var, :owner))

"Throw an `ArgumentError` unless a continuous `Variable{T}` can be made here."
function _check_continuous(T::Type, data)
    T === Float64 ||
        throw(ArgumentError("a continuous variable is a Float64, not a $T"))
    data === :accumulate ||
        throw(ArgumentError("a continuous variable's data is :accumulate, not :$data"))
    sim = current_simulation()
    (isnothing(sim) || isnothing(sim.process)) &&
        throw(ArgumentError("a continuous variable belongs to a process: create it " *
                            "within a process"))
    return nothing
end

"""
    _integrating(sim::Simulation, process::Process) -> Bool

Return whether `process` is working continuously in `sim`.
"""
_integrating(sim::Simulation, process::Process) =
    !isnothing(sim.continuous) &&
    any(integration -> integration.process === process,
        (sim.continuous::ContinuousState).active)

"""
    _leave_continuous!(sim::Simulation, process::Process)

Take `process` out of the processes working continuously in `sim`, if it is one, and
take its variables out of the state vector.
"""
function _leave_continuous!(sim::Simulation, process::Process)
    cs = sim.continuous::ContinuousState
    i = findfirst(integration -> integration.process === process, cs.active)
    isnothing(i) && return nothing
    deleteat!(cs.active, i)
    _leave_state_vector!(cs, process)
    return nothing
end

"Give the variables of `process` index 0: they are not in the state vector."
function _leave_state_vector!(cs::ContinuousState, process::Process)
    owned = get(cs.owned, process, nothing)
    isnothing(owned) || foreach(v -> setfield!(v, :index, 0), owned)
    return nothing
end

"Make the process that is running the owner of `var`, a continuous variable."
function _own!(var::Variable{Float64})
    sim = _sim()
    process = sim.process::Process
    setfield!(var, :owner, process)
    owned = get!(() -> Variable{Float64}[], _continuous(sim).owned, process)
    push!(owned, var)
    return nothing
end

"Set the derivative of `var`, for `var.dt = value`, while it is being evaluated."
function _set_derivative!(var::Variable, value)
    sim = current_simulation()
    cs = isnothing(sim) ? nothing : sim.continuous
    index = getfield(var, :index)
    # The variable must be in this simulation's state vector, not another's
    if isnothing(cs) || !(cs::ContinuousState).evaluating || index == 0 ||
       index > length(cs.vars) || cs.vars[index] !== var
        throw(ArgumentError("dt can only be set in the body of @work_continuously"))
    end
    (cs::ContinuousState).dydt[index] = Float64(value)
    return nothing
end

# Working continuously

"""
    @work_continuously until condition begin
        body
    end
    @work_continuously begin
        body
    end

Let the current process work continuously: its continuous variables change by the
differential equations whose derivatives `body` sets, with `v.dt = x`, while other events
and processes run. The process continues once `condition`, any `Bool` expression, holds,
at the time it becomes true, found to within about 1e-10 of a step; if it already holds,
at once. The condition always holds when the process continues. It is tested at the end
of each step, so one that holds only briefly within a step can be missed. Without a
condition, it works for ever. With no events left, no condition to wait for, no activity
waiting for its `@when` condition and no `until` time, the run ends; with `until`,
integration carries on to that time. Call it from a process only.

The integrator calls `body` and `condition` many times, at trial times and values, so
`body` should only compute derivatives and `condition` only test: they shouldn't
schedule anything, wait or set variables. It can read
any variable with `v[]`, including those of other processes, and `current_time()`. A
variable's `stats` and `history` read there are as of its last record, the last accepted
step or setting, not the trial time. A
variable whose derivative `body` doesn't set has derivative 0. The process's state is
`:working`.

An exception in `body` or `condition` makes the process fail: it is thrown here, its
`finally` blocks run, [`@with_resource`](@ref) gives back its units, and the run stops
with a [`ProcessError`](@ref) holding the original exception. When the integrator found
the exception, what is thrown here is an internal wrapper, so a `try` around
`@work_continuously` catches that, with the original exception in its `exception` field.
When `condition` throws as the process itself checks it, before the first step or on
resume, the `try` catches the original exception.
[`stop_simulation`](@ref) in `body` or `condition` stops the run at the last time the
variables were integrated to, with their values then; a later
[`start_simulation`](@ref) carries on integrating. But a `stop_simulation` thrown by
`condition` when the process itself checks it, before the first step or on resume, ends
the process, like `stop_simulation` anywhere in a process body, rather than pausing the
run. The process can be interrupted,
resumed and cancelled (see [`interrupt`](@ref) and [`cancel`](@ref)), but not
scheduled.

The integration's step sizes and tolerances are set with [`integration!`](@ref).

# Example
```julia
@process ingot() begin
    temp = Variable(60.0; continuous = true)
    @work_continuously until temp[] >= 2200.0 begin
        temp.dt = (2500.0 - temp[]) * 0.07
    end
end
```
"""
macro work_continuously(args...)
    if length(args) == 1
        condition, body = nothing, args[1]
    elseif length(args) == 3 && args[1] === :until
        condition, body = args[2], args[3]
    else
        throw(ArgumentError("expected @work_continuously until condition begin ... " *
                            "end, or @work_continuously begin ... end"))
    end
    Meta.isexpr(body, :block) ||
        throw(ArgumentError("the body of @work_continuously is a begin ... end block"))
    derivative = :(() -> ($(esc(body)); nothing))
    test = isnothing(condition) ? nothing : :(() -> $(esc(condition)))
    return :(_work_continuously($derivative, $test))
end

"""
    _work_continuously(derivative, condition)

Work continuously in the current process until `condition()` holds (see
[`@work_continuously`](@ref)), with `derivative()` setting the derivatives.
"""
function _work_continuously(derivative::Function, condition::Union{Nothing, Function})
    process = _own_process("@work_continuously")
    # Woken with the condition false, it was interrupted and resumed: it carries on
    while isnothing(condition) || !condition()
        cs = _continuous(_sim())
        push!(cs.active, Integration(process, derivative, condition))
        process_state!(process, :working)
        _pause!(process)
        failure = pop!(cs.failures, process, nothing)
        isnothing(failure) || throw(failure)
    end
    return nothing
end

"""
    integration!(; step = nothing, max_step = Inf, abstol = 1e-6, reltol = 0.0,
                 initial_step = 1e-6)

Set how the current simulation integrates its continuous variables (see
[`@work_continuously`](@ref)). With `step` a number, every step has that size, or
`max_step` if that is shorter, except where it is shortened to land on the time of an
event or of a condition becoming true. Otherwise steps are adaptive: the error of each
variable in a step is kept within `abstol + reltol * |v|`, steps are at most `max_step`,
and the first is `initial_step`. Call it in the body of
[`@simulation`](@ref), before the run.

`step`, `max_step` and `initial_step` must be positive, and the tolerances not negative,
or it throws an `ArgumentError`.

# Example
```julia
@simulation begin
    integration!(max_step = 1/60)
    @schedule at 0.0 generator()
    start_simulation(until = 1000.0)
end
```
"""
function integration!(; step::Union{Nothing, Real} = nothing, max_step::Real = Inf,
                      abstol::Real = 1e-6, reltol::Real = 0.0, initial_step::Real = 1e-6)
    isnothing(step) || step > 0 ||
        throw(ArgumentError("step must be positive, not $step"))
    max_step > 0 || throw(ArgumentError("max_step must be positive, not $max_step"))
    initial_step > 0 ||
        throw(ArgumentError("initial_step must be positive, not $initial_step"))
    abstol >= 0 || throw(ArgumentError("abstol can't be negative: $abstol"))
    reltol >= 0 || throw(ArgumentError("reltol can't be negative: $reltol"))
    cs = _continuous(_sim())
    cs.step = isnothing(step) ? nothing : Float64(step)
    cs.max_step = Float64(max_step)
    cs.w.abstol = Float64(abstol)
    cs.w.reltol = Float64(reltol)
    cs.h = Float64(initial_step)
    return nothing
end

# Integrating between events

"The shortest adaptive step: a step that would be shorter is an error."
const MIN_STEP = 1e-12

"The shortest step at time `t`: one that moves the clock."
_min_step(t::Float64) = max(MIN_STEP, 4eps(t))

"""
    _rebuild!(cs::ContinuousState)

Make the state vector of the variables of the processes in `cs.active`, in the order they
started, from the variables' current values, and give each variable its index.
"""
function _rebuild!(cs::ContinuousState)
    (; vars, y, dydt, w) = cs
    empty!(vars)
    for integration in cs.active
        owned = get(cs.owned, integration.process, nothing)
        isnothing(owned) || append!(vars, owned)
    end
    n = length(vars)
    resize!(y, n)
    resize!(dydt, n)
    resize!(w, n)
    for i in 1:n
        setfield!(vars[i], :index, i)
        y[i] = getfield(vars[i], :value)
    end
    return nothing
end

"""
    Derivatives(sim, cs)

The function `f!(dydt, t, y)` that the integrator calls: it puts the trial time and
values in `sim.time` and the variables, without recording them, and calls the body of
each active process to set the derivatives.
"""
struct Derivatives
    sim::Simulation
    cs::ContinuousState
end

function (d::Derivatives)(dydt::Vector{Float64}, t::Float64, y::Vector{Float64})
    cs = d.cs
    _try!(d.sim, cs, t, y)
    fill!(cs.dydt, 0.0)
    cs.evaluating = true
    try
        for integration in cs.active
            _derive(integration)
        end
    finally
        cs.evaluating = false
    end
    copyto!(dydt, cs.dydt)
    return nothing
end

"Put the values `y` in the variables `vars`, without recording them."
function _put!(vars::Vector{Variable{Float64}}, y::Vector{Float64})
    for i in eachindex(vars)
        setfield!(vars[i], :value, y[i])
    end
    return nothing
end

"Put the trial time `t` and values `y` in `sim`, without recording them."
function _try!(sim::Simulation, cs::ContinuousState, t::Float64, y::Vector{Float64})
    cs.trial = true
    _put!(cs.vars, y)
    sim.time = t
    return nothing
end

"Go back from a trial to the accepted time `t` and values `y`."
function _restore!(sim::Simulation, cs::ContinuousState, t::Float64, y::Vector{Float64})
    _try!(sim, cs, t, y)
    cs.trial = false
    return nothing
end

"""
Return whether any condition holds at the trial time `t` and values `y`: of a process
working continuously, or the `@when` condition of a waiting activity.
"""
function _holds_at!(sim::Simulation, cs::ContinuousState, t::Float64,
                    y::Vector{Float64})
    _try!(sim, cs, t, y)
    return any(_finished, cs.active) || _activity_ready(sim)
end

"Return whether the `@when` condition of any waiting activity of `sim` is true."
_activity_ready(sim::Simulation) =
    !isempty(sim.waiting_activities) && any(_can_start, sim.waiting_activities)

@noinline _integration_failed(t::Float64, problem::String) =
    error("continuous integration failed at time $t: $problem")

"""
    _advance!(sim::Simulation, t_end::Float64)

Integrate the continuous variables of `sim` from its time toward `t_end`, landing on
`t_end`. After each step, each variable's value is recorded. If a condition of a process
working continuously, or the `@when` condition of a waiting activity, holds at the end of
a step, the step is redone to the time the first one becomes true (see `_crossing`); the
processes whose conditions hold then are scheduled now, and it returns, so that the main
loop starts an activity whose condition holds. If any holds before the first step, they are scheduled
now at once.

If the derivative body or condition of a process throws, the variables and time go back
to the last accepted ones, the process leaves the integration, and it is scheduled
immediately, to fail where it is paused (see [`_ContinuousFailure`](@ref)); it returns.
If one stops the simulation, the variables and time go back to the last accepted ones,
the set is left as it is, and the `StopSimulation` is rethrown. So is an error of the
integration.
"""
function _advance!(sim::Simulation, t_end::Float64)
    cs = sim.continuous::ContinuousState
    _rebuild!(cs)
    (; vars, y, w) = cs
    t = sim.time        # the time of the accepted values, y
    try
        _wake_finished!(sim, cs) && return nothing  # an event may have made one hold
        f! = Derivatives(sim, cs)
        floor = 0.0     # the shortest step, just after a crossing not yet caught
        limit = Inf     # and the longest: the rest of the step that had it
        while t < t_end
            fixed = cs.step
            h = max(min(isnothing(fixed) ? cs.h : fixed, cs.max_step, limit), floor)
            # The last step lands on t_end, also when rounding leaves it short
            last = t_end - t <= h * (1 + 1e-9)
            last && (h = t_end - t)
            ratio = rkf45_step!(f!, w, t, y, h)
            _restore!(sim, cs, t, y)    # the accepted values and time again
            if isnothing(fixed)
                isfinite(ratio) ||
                    _integration_failed(t, "a derivative is not finite, or the error " *
                                           "can't be within a tolerance of 0")
                next = next_step(h, ratio)
                # A step at the floor is accepted whatever its error. The floor is
                # set only for the step after a missed crossing, and without this a
                # rejected one would be raised to the same size again, for ever
                if ratio > 1 && h > floor
                    next < _min_step(t) &&
                        _integration_failed(t, "the step size fell below " *
                                               "$(_min_step(t))")
                    cs.h = next
                    continue
                end
                # A step shortened to land on t_end says little about the next one
                cs.h = last ? max(cs.h, next) : next
            end
            all(isfinite, w.ynew) || _integration_failed(t, "a value is not finite")
            t1 = last ? t_end : t + h
            floor, limit = 0.0, Inf
            crossed = _holds_at!(sim, cs, t1, w.ynew)
            step_end = t1
            if crossed
                t1, floor = _crossing(sim, cs, f!, t, t1)
                # Redo the step to the crossing, accepted whatever its error
                rkf45_step!(f!, w, t, y, t1 - t)
                all(isfinite, w.ynew) || _integration_failed(t, "a value is not finite")
            end
            _restore!(sim, cs, t, y)
            # Recorded at the step's midpoint, so that the old value counts for the
            # first half of the step and the new one for the second (the trapezoid
            # rule, for time-weighted statistics)
            sim.time = t + (t1 - t) / 2
            for i in eachindex(vars)
                vars[i].value = w.ynew[i]
            end
            t = t1
            sim.time = t
            copyto!(y, w.ynew)
            _monitor!(sim)
            sim.running || return nothing     # the monitor stopped the run
            # The monitor scheduled something before t_end: the main loop runs it
            (isempty(sim.now_event_list) &&
             _next_time(sim.future_event_list) >= t_end) || return nothing
            # If none holds on the redone step, the next step catches it
            if crossed
                _wake_finished!(sim, cs) && return nothing
                # The main loop starts the activity
                _activity_ready(sim) && return nothing
                limit = step_end - t
            end
        end
    catch e
        # Back to the accepted values: the run stops there, or the process runs next,
        # and fails
        _restore!(sim, cs, t, y)
        e isa _Failing || rethrow()
        _leave_continuous!(sim, e.process)
        cs.failures[e.process] = e.failure
        schedule_immediate(sim, e.process.notice)
    end
    return nothing
end

"""
    _crossing(sim, cs, f!, t0, t1) -> (tb, tol)

Find a time in the step from `t0` to `t1` at which a condition becomes true, as it holds
at `t1` (the first, if it doesn't flip back within the step), by bisection on the cubic Hermite interpolation of the step, to within `tol`.
Return `tb`, the upper end of the bisection's bracket, and `tol`. The step's start is in
`cs.y` and the derivative there in `cs.w.f0`, and its end in `cs.w.ynew`; the trial
values are left in the variables.
"""
function _crossing(sim::Simulation, cs::ContinuousState, f!::Derivatives, t0::Float64,
                   t1::Float64)
    (; y, w) = cs
    y1 = w.ynew
    f1 = similar(y)
    f!(f1, t1, y1)                  # the derivative at the step's end
    tol = max(1e-10 * (t1 - t0), _min_step(t1))
    trial = similar(y)
    lo, hi = t0, t1
    while hi - lo >= tol
        mid = (lo + hi) / 2
        hermite!(trial, t0, y, w.f0, t1, y1, f1, mid)
        if _holds_at!(sim, cs, mid, trial)
            hi = mid
        else
            lo = mid
        end
    end
    return hi, tol
end

"""
    _wake_finished!(sim::Simulation, cs::ContinuousState) -> Bool

Take the processes whose conditions hold out of `cs.active`, and schedule them now, in
the order they started working continuously. Return whether there were any.
"""
function _wake_finished!(sim::Simulation, cs::ContinuousState)
    active = cs.active
    finished = nothing          # allocated only when a process finishes
    # Every condition first, so one that throws leaves the set as it was
    for integration in active
        if _finished(integration)
            isnothing(finished) && (finished = Integration[])
            push!(finished, integration)
        end
    end
    isnothing(finished) && return false
    filter!(integration -> !any(x -> x === integration, finished), active)
    for integration in finished
        _leave_state_vector!(cs, integration.process)
    end
    for integration in finished
        schedule_now(sim, integration.process.notice)
    end
    return true
end

_finished(integration::Integration) =
    !isnothing(integration.condition) &&
    _holds(integration)

"Return whether any process working continuously in `cs` has a condition."
_has_condition(cs::ContinuousState) =
    any(integration -> !isnothing(integration.condition), cs.active)
