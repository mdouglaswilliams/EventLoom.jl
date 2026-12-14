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

"""
    Simulation

A simulation represents the state of an execution. Specifically, it contains
the current time, current event, future event list, and control task for the
simulation.

# Fields

- `running::Bool`: true if this simulation is currently running
- `trace::Bool`: if true, each event and process state change is printed as
      it happens, which may produce a lot of output
- `time::Float64`: the simulation clock (i.e., current simulation time)
- `notice::Union{Notice, Nothing}`: the notice currently being executed or
      nothing
- `process::Union{Process, Nothing}`: the process currently being executed or
      nothing
- `now_event_list::Array{Notice, 1}`: the now event list
- `future_event_list::EventHeap`: the future event list, a binary heap (see
      [`EventHeap`](@ref))
- `control_task::Task`: the task executing the simulation
- `monitors::Array{Function, 1}`: functions called as the simulation runs
- `status::Union{Nothing, Bool}`: the status of the last stop (see
      [`stop_simulation`](@ref)), or nothing
- `error::Any`: the [`ProcessError`](@ref) of a process that failed during
      the run, or nothing; [`start_simulation`](@ref) throws it
- `resources::Base.IdSet{Any}`: the resources that have had processes queued
      in this simulation, so the run can find them at its end and
      [`interrupt`](@ref) can find a queued process
- `pending_waits::Vector{Any}`: the waits recorded at the end of the last run
      for processes still queued, so that continuing the run can replace them
- `waiting_activities::Vector{WaitingActivity}`: the activities waiting for their
      `@when` condition, the one that has waited longest first
- `expired::Vector{Any}`: the timers of the requests whose patience has run out
      at the current time, unless their units are freed now
- `visits::Base.IdSet{Any}`: the records of the processes in the system that are
      recorded in a [`ProcessStats`](@ref)
- `processes::Base.IdSet{Any}`: the processes that have started and not ended
      (see [`waiting_processes`](@ref))
- `started::UInt64`: a number that shows which of two simulations began to
      run first, or 0 if it hasn't run
- `left::Union{IdDict{Any, Float64}, Nothing}`: the time here when each
      [`Variable`](@ref) that went on to another simulation left this one

You should generally use [`@simulation`](@ref) to create and run a new
simulation.
"""
mutable struct Simulation
    running::Bool
    trace::Bool
    time::Float64
    notice::Union{Notice, Nothing}
    process::Union{Process, Nothing}
    now_event_list::Array{Notice, 1}
    future_event_list::EventHeap
    control_task::Task
    monitors::Array{Function, 1}
    status::Union{Nothing, Bool}
    error::Any
    resources::Base.IdSet{Any}       # Resource is defined later
    pending_waits::Vector{Any}       # of PendingWaits, also defined later
    waiting_activities::Vector{WaitingActivity}
    expired::Vector{Any}             # of RequestTimers, defined later
    visits::Base.IdSet{Any}          # of Visits, defined later
    processes::Base.IdSet{Any}       # of Processes
    started::UInt64
    left::Union{IdDict{Any, Float64}, Nothing}
    Simulation() = new(false,                        # running
                       false,                        # trace
                       0.0,                          # time
                       nothing,                      # notice
                       nothing,                      # process
                       Array{Notice, 1}(undef, 0),   # now_event_list
                       EventHeap(),                  # future_event_list
                       current_task(),               # control_task
                       Array{Function, 1}(undef, 0), # monitors
                       nothing,                      # status
                       nothing,                      # error
                       Base.IdSet{Any}(),            # resources
                       Any[],                        # pending_waits
                       WaitingActivity[],            # waiting_activities
                       Any[],                        # expired
                       Base.IdSet{Any}(),            # visits
                       Base.IdSet{Any}(),            # processes
                       0,                            # started
                       nothing)                      # left
end

# The current simulation is kept in a constant, typed Ref rather than a plain
# global, so code that reads it compiles to fast, type-stable code.
const CURRENT_SIMULATION = Ref{Union{Simulation, Nothing}}(nothing)

"""
    EventLoom.current_simulation()

Return the current simulation: the one whose [`@simulation`](@ref) body is
running, or `nothing` outside one.
"""
current_simulation() = CURRENT_SIMULATION[]

"""
    _sim()

Return the current simulation, or throw an error explaining that there isn't
one. Used internally wherever a simulation is required.
"""
@inline function _sim()
    sim = CURRENT_SIMULATION[]
    sim === nothing && _no_simulation()
    return sim
end

@noinline _no_simulation() =
    error("no simulation is running: run this within @simulation")

# Shortcut functions to fields in the current simulation

"""
    current_trace()

Return `true` if the current simulation is tracing. See
[`current_trace!`](@ref).
"""
current_trace() = _sim().trace

"""
    current_trace!(trace::Bool)

Turn tracing of the current simulation on or off. While it is on, each event
and each change in a process's state is printed with the time.
"""
current_trace!(trace::Bool) = _sim().trace = trace

"""
    current_time()

Return the current simulation's clock: the time of the event or process that
is running, or, after [`start_simulation`](@ref) returns, the time the run
ended.
"""
current_time() = _sim().time

"Returns the notice field of the current simulation."
current_notice() = _sim().notice

"Return the process that is running, or `nothing` in an event."
current_process() = _sim().process

"Return the value of the property key for the current process."
current_process_store(key::Symbol) = current_process().storage[key]

"Sets the value of the property key for the current process."
function current_process_store!(key::Symbol, value)
    current_process().storage[key] = value
end

"Returns the control_task field of the current simulation."
control_task() = _sim().control_task

"Make `sim` the current simulation."
function _set_current_simulation!(sim::Union{Simulation, Nothing})
    CURRENT_SIMULATION[] = sim
    return sim
end

# simulation function and @simulation macro

"""
    simulation(f, sim = Simulation())

Call `f()` within the simulation environment `sim` (by default, a new one) and
return its result. `f` runs in a new task, which becomes the simulation's
control task, with `sim` as the current simulation. Afterwards the previous
current simulation is restored, even if `f` throws, so simulations can be
nested.

An error in `f` is rethrown as a `TaskFailedException` that wraps the original
error and its backtrace.
"""
function simulation(f::Function, sim::Simulation = Simulation())
    task = @async begin
        old_simulation = current_simulation()
        _set_current_simulation!(sim)
        sim.control_task = current_task()
        sim.started == 0 && (sim.started = _next_seq())
        try
            f()
        finally
            _set_current_simulation!(old_simulation)
        end
    end
    return fetch(task)
end

"""
    @simulation begin
        <body>
    end

Executes the body within a new simulation environment and returns its value.
This is the easiest way to ensure a clean simulation environment. See
[`simulation`](@ref).
"""
macro simulation(body)
    :(simulation(() -> $(esc(body))))
end

"""
    @simulation sim begin
        <body>
    end

Executes the body within the specified simulation environment and returns its
value. See [`simulation`](@ref).
"""
macro simulation(sim, body)
    :(simulation(() -> $(esc(body)), $(esc(sim))))
end
