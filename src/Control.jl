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
    event_schedule(notice::Notice, event_list::EventHeap)

Add a notice to the given future event list. The notice gets a new insertion
number, so notices with the same time run in the order they were scheduled,
even when a notice (such as a process's) is scheduled more than once.
"""
function event_schedule(notice::Notice, event_list::EventHeap)
    notice.seq = _next_seq()
    push!(event_list, notice)
    return notice.element
end

"""
    _check_schedulable(sim::Simulation, element)

Throw an `ArgumentError` if `element` is a process that can't be scheduled: one
that has terminated, whose task can't run again, one that is already on one
of the simulation's event lists, or one working continuously. Events can always
be scheduled.
"""
function _check_schedulable(sim::Simulation, process::Process)
    process.state === :terminated &&
        throw(ArgumentError("$process has terminated, so it can't be scheduled again"))
    process.scheduled_in === sim &&
        throw(ArgumentError("$process is already scheduled"))
    _integrating(sim, process) &&
        throw(ArgumentError("$process is working continuously, so it can't be " *
                            "scheduled"))
    return nothing
end
_check_schedulable(::Simulation, _) = nothing     # events can be scheduled freely

"""
    _check_can_schedule(sim::Simulation, element)

Throw an `ArgumentError` if [`@schedule`](@ref) can't schedule `element`: if
[`_check_wakeable`](@ref) does, or if it is an interrupted process. Scheduling
that would skip the time it has left; [`resume`](@ref) keeps it.
"""
function _check_can_schedule(sim::Simulation, process::Process)
    _check_wakeable(sim, process)
    process.state === :interrupted &&
        throw(ArgumentError("$process has been interrupted, so it can't be " *
                            "scheduled: use resume to continue it"))
    return nothing
end
_check_can_schedule(::Simulation, _) = nothing

"""
    _check_wakeable(sim::Simulation, element)

Throw an `ArgumentError` if a model can't schedule or resume `element`: if
[`_check_schedulable`](@ref) does, or if it is a process waiting for a
resource or a message. Only [`release`](@ref), `@send` and `@accept` end those
waits; waking the process any other way would leave it in the queue.
"""
function _check_wakeable(sim::Simulation, process::Process)
    _check_schedulable(sim, process)
    process.state === :delayed &&
        throw(ArgumentError("$process is waiting for a resource or for a reply " *
                            "to a message, so it can't be scheduled"))
    process.state === :accepting &&
        throw(ArgumentError("$process is waiting for a message, so it can't " *
                            "be scheduled"))
    return nothing
end
_check_wakeable(::Simulation, _) = nothing

# Keep each process's scheduled_in up to date as its notice goes on or comes
# off an event list of `sim` (nothing when it comes off). Events need nothing.
_listed!(process::Process, sim) = (process.scheduled_in = sim; nothing)
_listed!(_, _) = nothing

# A notice going on an event list becomes its process's own, so interrupt
# finds it. A notice on the now list has insertion number 0, so a process is on
# the future event list exactly when it is listed and its notice's isn't 0.
_owns!(process::Process, notice::Notice) = (process.notice = notice; nothing)
_owns!(_, _) = nothing
_on_future_list(sim, process::Process) =
    process.scheduled_in === sim && process.notice.seq != 0

"""
    schedule(notice::Notice)
    schedule(sim::Simulation, notice::Notice)

Schedule the notice on the future event list for the specified simulation,
which defaults to the current simulation.
"""
schedule(notice::Notice) = schedule(_sim(), notice)
function schedule(sim::Simulation, notice::Notice)
    _check_schedulable(sim, notice.element)
    notice.time >= sim.time ||
        error("event time ($(notice.time)) less than simulation time ($(sim.time))")
    _listed!(notice.element, sim)
    _owns!(notice.element, notice)
    event_schedule(notice, sim.future_event_list)
end

"""
    schedule_now(notice::Notice)
    schedule_now(sim::Simulation, notice::Notice)

Schedule the notice on the now event list for the specified simulation, which
defaults to the current simulation. The notice is added at the end of the list.
"""
schedule_now(notice::Notice) = schedule_now(_sim(), notice)
function schedule_now(sim::Simulation, notice::Notice)
    _check_schedulable(sim, notice.element)
    notice.time = sim.time
    notice.seq = 0
    _listed!(notice.element, sim)
    _owns!(notice.element, notice)
    push!(sim.now_event_list, notice)
    return notice.element
end

"""
    schedule_immediate(notice::Notice)
    schedule_immediate(sim::Simulation, notice::Notice)

Schedule the notice on the now event list for the specified simulation, which
defaults to the current simulation. The notice is added at the beginning of the
list.
"""
schedule_immediate(notice::Notice) = schedule_immediate(_sim(), notice)
function schedule_immediate(sim::Simulation, notice::Notice)
    _check_schedulable(sim, notice.element)
    notice.time = sim.time
    notice.seq = 0
    _listed!(notice.element, sim)
    _owns!(notice.element, notice)
    pushfirst!(sim.now_event_list, notice)
    return notice.element
end

"""
    _schedulable(x)

Return `x`, the value of the expression given to [`@schedule`](@ref), if it is an
event, activity or process. Otherwise throw an `ArgumentError` that explains the
likely mistake.
"""
_schedulable(element::ActiveElement) = element
_schedulable(::Nothing) =
    throw(ArgumentError("@schedule needs an event, activity or process, got " *
                        "nothing. An ordinary function call, such as " *
                        "println(...), runs at once: put it in an @event, and " *
                        "schedule that"))
_schedulable(f::Function) =
    throw(ArgumentError("@schedule needs an event, activity or process, got " *
                        "the function $f. Call it to make one, as in $f(...)"))
_schedulable(x) =
    throw(ArgumentError("@schedule needs an event, activity or process, got " *
                        _short_string(x)))

"""
    @schedule now <expr>
    @schedule immediate <expr>

Schedule an event, activity or process, the value of `expr`, to run at the
current time. Both put it on the now event list, which runs before anything
else due at the current time that was scheduled with `at` or `in`. `now` puts it
at the end of the now list, after everything already scheduled `now` or
`immediate`, and `immediate` at the front, before all of them.

Scheduling a process that has suspended itself (see [`suspend`](@ref)) wakes
it. A process that has terminated, is already scheduled, or is waiting for a
[`Resource`](@ref) or a message can't be scheduled: that throws an
`ArgumentError`. To end such a wait early, use [`interrupt`](@ref). Nor can one
that has been interrupted: continue it with [`resume`](@ref).
"""
macro schedule(sym::Symbol, expr)
    if sym === :now
        return quote
            let element = _schedulable($(esc(expr)))
                if isa(element, Process)
                    _check_can_schedule(_sim(), element)
                    schedule_now(element.notice)
                else
                    schedule_now(Notice(current_time(), element))
                end
            end
        end
    end
    if sym === :immediate
        return quote
            let element = _schedulable($(esc(expr)))
                if isa(element, Process)
                    _check_can_schedule(_sim(), element)
                    schedule_immediate(element.notice)
                else
                    schedule_immediate(Notice(current_time(), element))
                end
            end
        end
    end
    throw(ArgumentError("Expected 'now' or 'immediate' as @argument keyword, given: $sym"))
end

"""
    @schedule at <time> <expr>
    @schedule in <delta> <expr>

Schedule an event, activity or process, the value of `expr`, to run at time `time`, or
`delta` time units from now. The time can't be earlier than the current time.
Something scheduled for `Inf` never runs.
Things scheduled with `at` or `in` for the same time run in the order they were
scheduled. Something scheduled `now` or `immediate` at that time runs before
those of them that haven't run yet.

Calling an event or process function, such as `arrive("Ann")`, only creates
the event or process; `@schedule` decides when it runs.

# Example
```julia
@simulation begin
    @schedule at 1.0 arrive("Ann")   # at time 1.0
    @schedule in 2.5 arrive("Bob")   # at time 2.5, 2.5 from now
    start_simulation()
end
```
"""
macro schedule(sym::Symbol, arg, expr)
    if sym === :at
        return quote
            let element = _schedulable($(esc(expr)))
                if isa(element, Process)
                    # Check before changing the notice, which may be on a list
                    _check_can_schedule(_sim(), element)
                    element.notice.time = $(esc(arg))
                    schedule(element.notice)
                else
                    schedule(Notice($(esc(arg)), element))
                end
            end
        end
    end
    if sym === :in
         return quote
            let element = _schedulable($(esc(expr)))
                if isa(element, Process)
                    # Check before changing the notice, which may be on a list
                    _check_can_schedule(_sim(), element)
                    element.notice.time = current_time() + $(esc(arg))
                    schedule(element.notice)
                else
                    schedule(Notice(current_time() + $(esc(arg)), element))
                end
            end
        end
    end
    throw(ArgumentError("Expected 'at' or 'in' as @argument keyword, given: $sym"))
end

# Simulation control routines

"Let `delay` time units pass in the current process: the shared part of
[`work`](@ref), [`hold`](@ref) and `EventLoom.wait`."
function wait_or_work(delay::Real)
    process = _own_process("work, hold and wait")
    delay >= 0 ||
        throw(ArgumentError("work, hold and wait need a delay of 0 or more, " *
                            "got $delay"))
    process_state!(process, :working)
    @schedule in delay process
    _pause!(process)
end

"""
    CancelProcess <: Exception

Thrown in a process, where it is waiting, by [`cancel`](@ref). It ends the
process without stopping the simulation.
"""
struct CancelProcess <: Exception end

"""
    _pause!(process::Process)

Go back to the main loop from `process`, the current process, until something
schedules it again. Throw a [`CancelProcess`](@ref) then if it was cancelled
meanwhile.
"""
function _pause!(process::Process)
    yieldto(control_task())
    _check_cancelled(process)
    return nothing
end

"Throw a [`CancelProcess`](@ref), once, if the current process was cancelled."
function _check_cancelled(process::Process)
    if process.cancelling
        process.cancelling = false      # so its cleanup can wait, if it needs to
        throw(CancelProcess())
    end
    return nothing
end

"""
    work(delay::Real)

Let `delay` time units pass in the current process: the process stops here,
other events and processes run, and it continues at `current_time() + delay`.
`delay` can't be negative. If it is `Inf`, the process waits until it is
interrupted or cancelled. Call it from a process only. Another event or
process can take the process off the clock with [`interrupt`](@ref).

[`hold`](@ref) does the same, for when the process is waiting rather than
working.
"""
work(delay::Real) = wait_or_work(delay)

"""
    hold(delay::Real)

The same as [`work`](@ref), for when the process is waiting rather than
working, for example a customer browsing or a machine cooling down. The name
comes from Simula, where `hold` lets simulated time pass in a process.
"""
hold(delay::Real) = wait_or_work(delay)

"""
    EventLoom.wait(delay::Real)

Another name for [`hold`](@ref). It isn't exported, because `Base` exports a
different `wait`; extending that one would change it for every package.
"""
wait(delay::Real) = wait_or_work(delay)

"""
    StopSimulation <: Exception

Thrown by [`stop_simulation`](@ref), [`succeed`](@ref) and [`fail`](@ref) to
stop the main loop of the current simulation at once. `status` is the value
[`start_simulation`](@ref) returns.
"""
struct StopSimulation <: Exception
    status::Union{Nothing, Bool}
end

"Record a stop of the current simulation with the given status."
function _stopped!(e::StopSimulation)
    sim = _sim()
    sim.status = e.status
    sim.running = false
    return nothing
end

"""
    ProcessError <: Exception

The error [`start_simulation`](@ref) throws when a process fails: an
exception escaped the body of `process` at simulated `time`. `exception` and
`backtrace` are the original error and where it happened.

Like any error in a [`@simulation`](@ref) body, it reaches the caller of
`@simulation` wrapped in a `TaskFailedException`; `err.task.exception` is the
`ProcessError`.
"""
struct ProcessError <: Exception
    process::Process
    time::Float64
    exception::Any
    backtrace::Any
end

function Base.showerror(io::IO, e::ProcessError)
    print(io, "ProcessError: process ", e.process.name, " failed at time ",
          e.time, ":\n")
    showerror(io, e.exception, e.backtrace)
end

"Record the failure of the current process and stop the current simulation."
function _failed!(exception, backtrace)
    sim = _sim()
    sim.error = ProcessError(sim.process, sim.time, exception, backtrace)
    sim.running = false
    return nothing
end

"""
    start_simulation(; until = Inf)

This is the main simulation loop. It runs events and processes in time order
until there are none left or the simulation is stopped, and returns the status
given to [`stop_simulation`](@ref), or `nothing`. While processes are working
continuously (see [`@work_continuously`](@ref)), it integrates their variables
between events, and a process's condition, or a waiting activity's `@when`
condition, that can still become true keeps the run going.

With `until`, the run ends at that time: everything due up to and including
`until` runs, later events and processes stay scheduled, and the clock is set
to `until`, even if nothing is left to run. Processes that nothing can wake don't
keep the run going; [`waiting_processes`](@ref) lists them. A simulation stopped before then
keeps the time it was stopped. `until` can't be earlier than the current time.

An error in an event stops the run and is rethrown. An error in a process
stops the run too, and is thrown as a [`ProcessError`](@ref), which names the
process.

When the run ends, each process still waiting for a [`Resource`](@ref) has the
time it has waited so far recorded in the resource's `wait` variable. So does
each activity still waiting, in its [`ActivityStats`](@ref), and each process
still in the system, in its [`ProcessStats`](@ref), if it has one.

Called again, after a stop or with a later `until`, it continues the run from where it stopped. The
waits and times recorded for those are then replaced by the full ones.

It can't be called from an event or process of the simulation it runs, which
throws an error. To run a simulation within another, give it its own
[`@simulation`](@ref).

# Example
```julia
@simulation begin
    @schedule at 0.0 arrivals(tellers)
    start_simulation(until = 100.0)      # warm up
    reset_stats!(tellers)
    start_simulation(until = 1100.0)     # gather statistics for 1000
end
```
"""
function start_simulation(; until::Real = Inf)
    sim = _sim()
    sim.running &&
        error("the simulation is already running: start_simulation can't be " *
              "called from one of its events or processes")
    until >= sim.time ||
        throw(ArgumentError("until ($until) must not be earlier than the " *
                            "current time ($(sim.time))"))
    _retract_pending_waits!(sim)
    sim.status = nothing
    sim.error = nothing
    sim.running = true
    try
        _run!(sim, Float64(until))
    finally
        # Also when an event or process failed
        sim.running = false
        sim.notice = nothing
        sim.process = nothing
    end
    _record_pending_waits!(sim)
    return sim.status
end

"""
    _expire_timers!(sim::Simulation)

Act on the first timer that is due and still live: a [`RequestTimer`](@ref)
whose patience has run out, or a [`SelectTimer`](@ref) or
[`SendTimer`](@ref) whose `@else` deadline has come (see `_expire!`). Return
`false` if none does anything.

The main loop calls it when nothing else is due at the current time, so a process
whose units are freed, that is sent a message, or whose message is accepted, at
that very time gets them.
"""
function _expire_timers!(sim::Simulation)
    while !isempty(sim.expired)
        timer = popfirst!(sim.expired)
        _is_live(timer) || continue
        _expire!(sim, timer) && return true
    end
    return false
end

"""
    _run!(sim::Simulation, until::Float64)

Run the events and processes of `sim` until none are left, the next is later
than `until`, or it is stopped. Unless it is stopped, the clock ends at
`until`, if that is finite.
"""
function _run!(sim::Simulation, until::Float64)
    while sim.running
        # Once nothing else is due now, start a waiting activity if one can, or
        # else let a process give up a request whose patience has run out, or
        # an @select whose @else deadline has come
        if !(isempty(sim.waiting_activities) && isempty(sim.expired)) &&
           isempty(sim.now_event_list) &&
           _next_time(sim.future_event_list) > sim.time
            try
                (_start_waiting!(sim) || _expire_timers!(sim)) && continue
            catch e
                # A @when condition can stop the simulation
                e isa StopSimulation || rethrow()
                _stopped!(e)
                continue
            end
        end
        # Once nothing is due now, integrate the processes working continuously
        # up to the next event, or until; with nothing to wait for, no process that
        # can finish and no activity waiting for a condition, the run ends
        if !isnothing(sim.continuous) && isempty(sim.now_event_list) &&
           !isempty((sim.continuous::ContinuousState).active)
            t_end = min(_next_time(sim.future_event_list), until)
            if t_end > sim.time
                t_end == Inf && !_has_condition(sim.continuous::ContinuousState) &&
                    isempty(sim.waiting_activities) && break
                try
                    _advance!(sim, t_end)
                catch e
                    # A derivative body or condition can stop the simulation
                    e isa StopSimulation || rethrow()
                    _stopped!(e)
                end
                continue
            end
        end
        # Nothing is ever due at Inf, so the clock doesn't go there
        if isempty(sim.now_event_list)
            next = _next_time(sim.future_event_list)
            (next > until || next == Inf) && break
        end
        # The now event list first, then the future event list, which has a
        # notice that isn't stale, or the loop would have ended above
        notice = isempty(sim.now_event_list) ?
            _pop_live!(sim.future_event_list)::Notice :
            popfirst!(sim.now_event_list)
        sim.notice = notice
        element = notice.element
        _listed!(element, nothing)   # off the list
        # Update the simulation time
        sim.time = notice.time
        # If it is a simple event, or one of an activity's, execute it
        if element isa Event || element isa Activity ||
           element isa ActivityStart || element isa ActivityStop
            if sim.trace
                @printf("%9.3f: %s\n", sim.time, _trace_name(element))
            end
            try
                _occur!(element)
            catch e
                e isa StopSimulation || rethrow()
                _stopped!(e)
            end
        # If it is process, yield to that process's task (a process that stops
        # the simulation or fails records it itself; see @process)
        elseif element isa Process
            sim.process = element
            # A terminated process's task is parked for good in its finally
            # block, and switching to it would never return, so fail instead
            element.state === :terminated &&
                error("$element has terminated, so it can't run again")
            process_state!(element, :active)
            yieldto(element.task)
            if !isnothing(sim.error)
                err = sim.error
                sim.error = nothing
                throw(err)
            end
        elseif element isa RequestTimer || element isa SelectTimer ||
               element isa SendTimer
            # Nothing in the model has changed yet, so no monitor call
            push!(sim.expired, element)
            sim.notice = nothing
            continue
        else
            error("Event is not an Event, Activity or Process")
        end
        sim.notice = nothing
        sim.process = nothing
        _monitor!(sim)
    end
    if sim.running && until < Inf
        sim.time = until
        _monitor!(sim)
    end
    return nothing
end

"""
    monitor!(f)

Set the monitor of the current simulation to the function `f()`, or remove it with
`monitor!(nothing)`; `f` can be any function or callable object. EventLoom calls the
monitor after each event, activity start or stop, or stretch of a process that runs,
after each step of the integration of continuous variables (see
[`@work_continuously`](@ref)), and when the clock moves to the `until` time of
[`start_simulation`](@ref), with the clock and the variables at that time. A monitor can be set before the run or during it, from an event or a
process; a nested simulation has its own.

A monitor should only look at the model, for example to draw it, not change it. A
value it sets for a continuous variable while variables are being integrated is
overwritten by the next step. Anything it schedules runs in time order, as from an
event.
[`stop_simulation`](@ref) in a monitor stops the run, and an error in it stops the run
with that error.

# Example
```julia
@simulation begin
    monitor!(() -> println("At ", current_time(), " the level is ", level[]))
    @schedule at 0.0 tank()
    start_simulation()
end
```
"""
function monitor!(f)
    _sim().monitor = f
    return nothing
end

"Call the monitor of `sim`, if it has one and the run hasn't stopped."
@inline function _monitor!(sim::Simulation)
    monitor = sim.monitor
    (isnothing(monitor) || !sim.running) && return nothing
    _call_monitor(sim, monitor)
    return nothing
end

@noinline function _call_monitor(sim::Simulation, monitor)
    try
        monitor()
    catch e
        e isa StopSimulation || rethrow()
        sim.status = e.status
        sim.running = false
    end
    return nothing
end

"""
    stop_simulation(status = nothing)

Stop the current simulation at once, from an event or a process: the rest of
the event or process body doesn't run, and [`start_simulation`](@ref) returns
`status`. A process that stops the simulation is terminated.
"""
stop_simulation(status::Union{Nothing, Bool} = nothing) =
    throw(StopSimulation(status))

"Stop the current simulation with status `true`, to indicate success."
succeed() = stop_simulation(true)

"Stop the current simulation with status `false`, to indicate failure."
fail() = stop_simulation(false)

# Advanced process control

"""
    suspend()

Stop the current process until something else schedules it again, for
example an event that runs `@schedule now p`. Call it from a process only.
"""
function suspend()
    process = _own_process("suspend")
    process_state!(process, :suspended)
    _pause!(process)
end

"""
    interrupt(process::Process)

Interrupt the execution of a waiting process and return its notice, to pass to
[`resume`](@ref) to continue the process later.

- A process that is working or holding (see [`work`](@ref)) is taken off the
  future event list, and the notice's `time` is set to the time remaining.
- A process waiting for a [`Resource`](@ref) is taken out of the resource's
  queue, and the notice's `time` is 0. Resumed, it asks for the resource
  again: it takes the units if it can, or joins the queue behind the others
  with its priority. Its wait, from its first request, is recorded once it
  gets them, or when the run ends, as for a process in the queue. To take
  a process out of the queue for good, use [`cancel`](@ref).
- A process waiting in [`@accept`](@ref) for a message stops waiting, and
  the notice's `time` is 0. Resumed, it waits again, and takes at once a
  message that arrived meanwhile. Messages sent to it while it is interrupted
  stay in its queue.
- A process working continuously (see [`@work_continuously`](@ref)) stops
  integrating, and its variables keep their values. The notice's `time` is 0.
  Resumed, it carries on working continuously from those values, until its
  condition holds.

Throws an `ArgumentError` for a process that is doing none of these.
"""
function interrupt(process::Process)
    sim = _sim()
    if _on_future_list(sim, process)
        notice = process.notice
        notice.seq = 0               # its heap entry is now stale, and skipped
        _listed!(process, nothing)
        notice.time -= current_time()
    elseif process.state === :delayed && _leave_queue!(sim, process)
        notice = process.notice
        notice.time = 0.0
    elseif process.state === :accepting && isnothing(process.scheduled_in)
        notice = process.notice
        notice.time = 0.0
    elseif _integrating(sim, process)
        _leave_continuous!(sim, process)
        notice = process.notice
        notice.time = 0.0
    else
        throw(ArgumentError("$process is not waiting on the future event " *
                            "list, for a resource or for a message, or " *
                            "working continuously, so it can't be interrupted"))
    end
    process_state!(process, :interrupted)
    return notice
end

"""
    resume(process::Process, notice::Notice)

Resume the execution of a suspended or interrupted process. `notice.time` is
the time remaining, as [`interrupt`](@ref) leaves it, so the process continues
that long after the current time.

Throws an `ArgumentError`, and changes nothing, if `notice` isn't for the
process (`notice.element === process`), if `notice.time` is negative, or if
the process has terminated, is already scheduled, or is waiting for a
[`Resource`](@ref) or a message.
"""
function resume(process::Process, notice::Notice)
    notice.element === process ||
        throw(ArgumentError("the notice is for $(notice.element), not " *
                            "$process, so it can't resume it"))
    # Check everything before changing the process or its notice
    sim = _sim()
    _check_wakeable(sim, process)
    notice.time >= 0 ||
        throw(ArgumentError("resume needs a notice time of 0 or more, got " *
                            "$(notice.time)"))
    process_state!(process, :working)
    notice.time += sim.time
    schedule(sim, notice)
end

"""
    cancel(process::Process)

End a process, for example a customer who gives up waiting. Return `true`, or
`false` if it has already ended or been cancelled.

The process is taken out of whatever it is waiting for: the clock, the queue of
a [`Resource`](@ref) or a message. It can also be suspended or interrupted. It
runs next, at the current time, once the event or process that called `cancel`
ends or waits. An exception is then thrown where it was waiting, so its
`finally` blocks run, and [`@with_resource`](@ref) gives back its units. The
simulation carries on.

- A process that hasn't started never runs.
- A process can cancel itself, which ends it at once.
- The wait of a process in a resource's queue, or interrupted while it was in it,
  is recorded in the resource's `abandoned` variable, not in `wait`. Its time in the system is recorded in its [`ProcessStats`](@ref),
  if it has one.
- Units taken with [`request`](@ref) are given back only if the process does it,
  in a `finally` block.
- A `catch` in the process that catches every exception also catches this one,
  and the process carries on.
- If it has been sent a message it hasn't answered, [`@send`](@ref) throws an
  `ArgumentError` in the sender.

To give up a [`request`](@ref) after some time, use its `patience` instead. The
process then carries on, and no event is left scheduled if it is served.

Throws an `ArgumentError` if the process is running, or scheduled, in another
simulation.

# Example
```julia
@event give_up(p) begin
    p.state === :delayed && cancel(p)    # only if it is still waiting
end

@simulation begin
    p = customer(tellers)
    @schedule at 0.0 p
    @schedule at 5.0 give_up(p)
    start_simulation()
end
```
"""
function cancel(process::Process)
    sim = _sim()
    process === sim.process && throw(CancelProcess())
    (process.state === :terminated || process.cancelling) && return false
    (process.state === :active ||
     !(process.scheduled_in === sim || isnothing(process.scheduled_in))) &&
        throw(ArgumentError("$process is in another simulation, so it can't " *
                            "be cancelled in this one"))
    _stop_waiting!(sim, process)
    # Not its state, which interrupt changes even before it has started
    if !istaskstarted(process.task)
        process_state!(process, :terminated)
        _refuse_queued!(process)
    else
        process.cancelling = true
        schedule_immediate(sim, process.notice)
    end
    return true
end

"Take a process that isn't running out of whatever it is waiting for."
function _stop_waiting!(sim::Simulation, process::Process)
    if _on_future_list(sim, process)
        process.notice.seq = 0          # its heap entry is now stale, and skipped
    elseif process.scheduled_in === sim
        filter!(notice -> notice.element !== process, sim.now_event_list)
    elseif process.state === :delayed && !isnothing(process.sending)
        # Take back its message, if it hasn't been accepted. If it has, _reply!
        # sees that the process no longer waits for a response
        callee, message = process.sending
        filter!(queued -> queued !== message, callee.queue)
    elseif process.state === :delayed
        _leave_queue!(sim, process; abandon = true)
    elseif _integrating(sim, process)
        _leave_continuous!(sim, process)
    end
    _abandon_interrupted!(sim, process)
    process.sending = nothing
    _listed!(process, nothing)
    return nothing
end
