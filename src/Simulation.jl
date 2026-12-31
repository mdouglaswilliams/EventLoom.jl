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
- `expired::Vector{Any}`: the timers whose time has come, of requests whose
      patience has run out and of `@else` deadlines in [`@select`](@ref)
      at the current time, unless their units are freed now
- `visits::Base.IdSet{Any}`: the records of the processes in the system that are
      recorded in a [`ProcessStats`](@ref)
- `processes::Base.IdSet{Any}`: the processes that have started and not ended
      (see [`waiting_processes`](@ref))
- `started::UInt64`: a number that shows which of two simulations began to
      run first, or 0 if it hasn't run
- `left::Union{IdDict{Any, Float64}, Nothing}`: the time here when each
      [`Variable`](@ref) that went on to another simulation left this one
- `continuous::Union{Nothing, ContinuousState}`: the state of continuous
      simulation: its variables and integrator, or nothing until it is needed
- `monitor::Any`: the function [`monitor!`](@ref) set, called after each event,
      process step and integration step, or nothing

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
    status::Union{Nothing, Bool}
    error::Any
    resources::Base.IdSet{Any}       # Resource is defined later
    pending_waits::Vector{Any}       # of PendingWaits, also defined later
    waiting_activities::Vector{WaitingActivity}
    expired::Vector{Any}             # of RequestTimers, SelectTimers and SendTimers, defined later
    visits::Base.IdSet{Any}          # of Visits, defined later
    processes::Base.IdSet{Any}       # of Processes
    started::UInt64
    left::Union{IdDict{Any, Float64}, Nothing}
    continuous::Any                  # a ContinuousState (defined later) or nothing
    monitor::Any                     # a function called after each step, or nothing
    Simulation() = new(false,                        # running
                       false,                        # trace
                       0.0,                          # time
                       nothing,                      # notice
                       nothing,                      # process
                       Array{Notice, 1}(undef, 0),   # now_event_list
                       EventHeap(),                  # future_event_list
                       current_task(),               # control_task
                       nothing,                      # status
                       nothing,                      # error
                       Base.IdSet{Any}(),            # resources
                       Any[],                        # pending_waits
                       WaitingActivity[],            # waiting_activities
                       Any[],                        # expired
                       Base.IdSet{Any}(),            # visits
                       Base.IdSet{Any}(),            # processes
                       0,                            # started
                       nothing,                      # left
                       nothing,                      # continuous
                       nothing)                      # monitor
end

"Prints the simulation and its time to the IO stream."
Base.show(io::IO, sim::Simulation) = print(io, "Simulation at time ", sim.time)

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
current_process_store(key::Symbol) =
    _storing_process("current_process_store").storage[key]

"Sets the value of the property key for the current process."
function current_process_store!(key::Symbol, value)
    _storing_process("current_process_store!").storage[key] = value
end

"Return the current process, or throw an error that says `name` needs one."
function _storing_process(name::String)
    process = current_process()
    isnothing(process) && error("$name must be called within a process")
    return process
end

"Returns the control_task field of the current simulation."
control_task() = _sim().control_task

# Held while the current simulation changes, as tasks on several threads may try
const CURRENT_LOCK = ReentrantLock()

"""
    _enter!(sim::Simulation, task::Task)

Make `sim` the current simulation, with `task` as its control task. Return what
[`_leave!`](@ref) needs to undo that: the simulation that was current, and the
control task `sim` had, which matter when simulations are nested.

Throw an error if the simulation that is current is another task's. There is one
current simulation for the whole Julia session, so the two would mix up their
clocks and processes.
"""
function _enter!(sim::Simulation, task::Task)
    lock(CURRENT_LOCK) do
        current = CURRENT_SIMULATION[]
        isnothing(current) || _runs_in(current, current_task()) ||
            error("a simulation is already running in another task: " *
                  "simulations can't run at the same time, with @async or on " *
                  "several threads, so run them one after another, or in " *
                  "separate Julia processes")
        previous = (current, sim.control_task)
        CURRENT_SIMULATION[] = sim
        sim.control_task = task
        return previous
    end
end

"Undo [`_enter!`](@ref), which returned `previous`."
function _leave!(sim::Simulation, previous)
    lock(CURRENT_LOCK) do
        CURRENT_SIMULATION[], sim.control_task = previous
    end
    return nothing
end

"Return whether `task` runs the body or an event of `sim`, or its current process."
_runs_in(sim::Simulation, task::Task) =
    task === sim.control_task ||
    (!isnothing(sim.process) && task === sim.process.task)

# simulation function and @simulation macro

"""
    simulation(f, sim = Simulation())

Call `f()` within the simulation environment `sim` (by default, a new one) and
return its result. `f` runs in a new task, which becomes the simulation's
control task, with `sim` as the current simulation. Afterwards the previous
current simulation is restored, even if `f` throws.

Simulations can be nested, but can't run at the same time in different tasks, with
`@async` or on several threads. That throws an error.

An error in `f` is rethrown as a `TaskFailedException` that wraps the original
error and its backtrace.
"""
function simulation(f::Function, sim::Simulation = Simulation())
    task = @task f()
    previous = _enter!(sim, task)
    sim.started == 0 && (sim.started = _next_seq())
    try
        Base.schedule(task)
        return fetch(task)
    finally
        # Here, not in the task, as Ctrl-C can end the fetch and not the task
        _leave!(sim, previous)
    end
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
