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

# Activities
# An activity is two events: the activity itself, which runs its start section
# and works out its duration, and an ActivityStop, which runs its stop section.
# One with a condition (@when) first joins the simulation's waiting list, and an
# ActivityStart starts it once its condition is true; see _start_waiting!.

"""
    Activity

Represents an activity in a simulation: something that takes time, with a start
event, a duration and a stop event. Make one with an [`@activity`](@ref)
function.

# Fields
- `name::String`: the name of the activity (used in tracing)
- `stats::Union{Function, Nothing}`: returns the [`ActivityStats`](@ref) to
      record the activity in, or nothing if it isn't recorded
- `condition::Union{Function, Nothing}`: returns whether the activity can start,
      or nothing if it doesn't wait for a condition
- `start::Function`: runs the start section, works out the duration, and
      returns them as an `ActivityPlan`

As for an [`Event`](@ref), the name is built only when it is read.
"""
struct Activity <: ActiveElement
    name::Union{String, CallName}
    stats::Union{Function, Nothing}
    condition::Union{Function, Nothing}
    start::Function
end

# `name` is always read as a String; see CallName
Base.getproperty(activity::Activity, field::Symbol) =
    field === :name ? string(getfield(activity, :name)) :
                      getfield(activity, field)

"Prints the activity name to the IO stream."
Base.show(io::IO, activity::Activity) =
    print(io, "Activity $(activity.name)")

"""
    ActivityPlan(duration, stop)

What starting an [`Activity`](@ref) gives: how long it lasts, and the function
that runs its stop section.
"""
struct ActivityPlan
    duration::Any
    stop::Function
end

"""
    WaitingActivity(activity, stats, time)

An [`Activity`](@ref) in a simulation's waiting list since `time`, and the
[`ActivityStats`](@ref) to record it in, or nothing.

# Other fields
- `counted::Bool`: true once it is in the queue length of `stats`. That is when
      it couldn't start before the clock moved on
- `recorded::Bool`: true once its wait is in the `wait` variable of `stats`
"""
mutable struct WaitingActivity
    activity::Activity
    stats::Any              # ActivityStats is defined later
    time::Float64
    counted::Bool
    recorded::Bool
end

WaitingActivity(activity::Activity, stats, time::Float64) =
    WaitingActivity(activity, stats, time, false, false)

"""
    ActivityStart(activity, stats)

The start event of an [`Activity`](@ref) that waited for its condition. `stats`
is the [`ActivityStats`](@ref) to record it in, or nothing.
"""
struct ActivityStart <: ActiveElement
    activity::Activity
    stats::Any
end

Base.show(io::IO, start::ActivityStart) = print(io, start.activity, " start")

"""
    ActivityStop(activity, stats, proc)

The stop event of an [`Activity`](@ref) that has started. `proc` runs the stop
section. `stats` is the [`ActivityStats`](@ref) to record it in, or nothing.
"""
struct ActivityStop <: ActiveElement
    activity::Activity
    stats::Any
    proc::Function
end

Base.show(io::IO, stop::ActivityStop) = print(io, stop.activity, " stop")

# How an event is shown in the trace: an activity's events are told apart
_trace_name(element::ActiveElement) = string(element)
_trace_name(activity::Activity) =
    string(activity, isnothing(activity.condition) ? " start" : " waiting")

"""
    _occur!(element)

Run an event, or the start or the stop of an activity. An activity with a
condition joins the waiting list instead of starting.
"""
_occur!(event::Event) = event.proc()
function _occur!(stop::ActivityStop)
    _record_stop!(stop.stats)
    return stop.proc()
end
_occur!(start::ActivityStart) = _start!(start.activity, start.stats)
function _occur!(activity::Activity)
    stats = isnothing(activity.stats) ? nothing : activity.stats()
    stats isa Union{ActivityStats, Nothing} ||
        throw(ArgumentError("the @stats of $activity must be an " *
                            "ActivityStats or nothing, got $stats"))
    if isnothing(activity.condition)
        _start!(activity, stats)
    else
        sim = _sim()
        push!(sim.waiting_activities, WaitingActivity(activity, stats, sim.time))
    end
    return nothing
end

"Start an activity: run its start section, and schedule its stop."
function _start!(activity::Activity, stats)
    plan = activity.start()
    plan isa ActivityPlan ||
        error("$activity can't start: return can't be used in its @start or " *
              "@duration section")
    duration = plan.duration
    duration isa Real && duration >= 0 ||
        throw(ArgumentError("the duration of $activity must be a number, 0 " *
                            "or more, got $duration"))
    schedule(Notice(current_time() + duration,
                    ActivityStop(activity, stats, plan.stop)))
    _record_start!(stats)
    return nothing
end

"""
    _start_waiting!(sim::Simulation)

Schedule the start, immediately, of the activity that has waited longest of
those whose condition is now true. Return `false` if there is none. Those that
are left then have to wait, so they are counted in the queue length of their
statistics.

The main loop calls it when nothing else is due at the current time, and again
after the activity has started, because that can change the other conditions.
"""
function _start_waiting!(sim)
    ndx = findfirst(_can_start, sim.waiting_activities)
    if isnothing(ndx)
        _count_waiting!(sim.waiting_activities)
        return false
    end
    waiting = sim.waiting_activities[ndx]
    deleteat!(sim.waiting_activities, ndx)
    _record_end_of_wait!(waiting.stats, waiting)
    schedule_immediate(sim, Notice(sim.time, ActivityStart(waiting.activity,
                                                           waiting.stats)))
    return true
end

"Return whether the condition of a waiting activity is true."
function _can_start(waiting::WaitingActivity)
    activity = waiting.activity
    value = activity.condition()
    value isa Bool ||
        throw(ArgumentError("the @when condition of $activity must be true " *
                            "or false, got $value"))
    return value
end

"""
    waiting_activities(sim = current_simulation())

Return the activities that are waiting for their `@when` condition (see
[`@activity`](@ref)), the one that has waited longest first. After a run, it
shows the activities that never started.
"""
waiting_activities(sim = _sim()) =
    Activity[waiting.activity for waiting in sim.waiting_activities]

"""
    _activity_sections(body)

Split the body of an [`@activity`](@ref) into its statistics, condition, start,
duration and stop expressions, each wrapped in `Some`, or `nothing` if it is left out. Throw
an `ArgumentError` for anything else in the body, if there is no duration, or if
a section is repeated or out of order.
"""
function _activity_sections(body::Expr)
    names = Symbol.(("@stats", "@when", "@start", "@duration", "@stop"))
    sections = Union{Some, Nothing}[nothing for _ in names]
    latest = 0
    for ex in body.args
        ex isa LineNumberNode && continue
        ndx = Meta.isexpr(ex, :macrocall) ? findfirst(==(ex.args[1]), names) :
                                            nothing
        isnothing(ndx) &&
            throw(ArgumentError("@activity: the body can only have @stats, " *
                                "@when, @start, @duration and @stop " *
                                "sections, given $ex"))
        ndx > latest ||
            throw(ArgumentError("@activity: the sections must be @stats, " *
                                "@when, @start, @duration and @stop, once " *
                                "each at most, in that order"))
        # The arguments are the macro's name, a line number and the section
        length(ex.args) == 3 ||
            throw(ArgumentError("@activity: $(names[ndx]) takes one " *
                                "expression or begin ... end block"))
        sections[ndx] = Some(ex.args[3])
        latest = ndx
    end
    isnothing(sections[4]) &&
        throw(ArgumentError("@activity: the body needs a @duration section"))
    return sections
end

"""
    @activity <sig> begin
        @stats <stats>
        @when <condition>
        @start begin
            <body>
        end
        @duration <expr>
        @stop begin
            <body>
        end
    end

Define a function with the specified signature that, when called, creates an
[`Activity`](@ref): something that takes time. When the activity runs, its
start section runs, then `expr` gives its duration, and its stop section runs
that much later. Schedule it with [`@schedule`](@ref), as an event.

Variables set in the start section can be used in the other two, and each
activity has its own. But if `@activity` is used inside a function, or another
block with local variables, a variable of the same name there is used instead,
and all the activities share it. Write `local x = ...` in the start section to
avoid that. Only `@duration` is required. The duration is worked out after the
start section, and must be 0 or more.

With `@when`, the activity waits, from the time it is scheduled for, until
`condition` is true. The conditions of waiting activities are checked once
everything due at the current time has run, the one that has waited longest
first. One activity starts at a time, and the conditions are then checked again,
so each sees what the last one changed. The condition:

- must be `true` or `false`, and shouldn't change anything, because it can be
  checked many times;
- can use the arguments, but not variables set in the start section;
- is checked only at times when something else happens, so a condition on
  [`current_time`](@ref) doesn't wake the activity by itself.

A run ends when only waiting activities are left, as nothing can change their
conditions. [`waiting_activities`](@ref) lists them.

With `@stats`, the activity is recorded in `stats`, an [`ActivityStats`](@ref):
how long it waits, and when it is in progress. `stats` can use the arguments.
Nothing is recorded if it is `nothing`.

An activity is made of events, so it can't wait for a [`Resource`](@ref) with
[`request`](@ref), or be interrupted. Use a [`@process`](@ref) for that. Don't
use `return` in the start section or the duration.

Positional, typed, default, slurped (`xs...`) and keyword arguments are
supported, as in [`@event`](@ref).

# Example
```julia
@activity service(customer, idle) begin
    @when !isempty(idle)                  # wait for a teller
    @start begin
        teller = pop!(idle)
        println(teller, " starts serving ", customer)
    end
    @duration 2.0 + 8.0 * rand()
    @stop begin
        println(teller, " finishes serving ", customer)
        push!(idle, teller)
    end
end

@simulation begin
    @schedule at 0.0 service("Ann", ["Tom", "Sue"])
    start_simulation()
end
```
"""
macro activity(sig, body)
    f, xs = _check_signature(sig, body, "@activity")
    argvals, kwvals = _call_values(xs, "@activity")
    sections = _activity_sections(body)
    # A section that is left out is an expression that does nothing
    stats, when, start, duration, stop =
        map(section -> something(section, Some(nothing)), sections)
    stats = isnothing(sections[1]) ? nothing : :(() -> $(esc(stats)))
    condition = isnothing(sections[2]) ? nothing : :(() -> $(esc(when)))
    fname = string(f)   # Computed once, at macro expansion time
    # The stop section is a closure inside the start's, so it sees its variables
    quote
        $(esc(sig)) =
            Activity(CallName($fname, ($(argvals...),), ($(kwvals...),)),
                     $stats,
                     $condition,
                     () -> begin
                         $(esc(start))
                         ActivityPlan($(esc(duration)), () -> $(esc(stop)))
                     end)
    end
end
