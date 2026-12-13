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

# Activities
# An activity is two events: the activity itself, which runs its start section
# and works out its duration, and an ActivityStop, which runs its stop section.

"""
    Activity

Represents an activity in a simulation: something that takes time, with a start
event, a duration and a stop event. Make one with an [`@activity`](@ref)
function.

# Fields
- `name::String`: the name of the activity (used in tracing)
- `start::Function`: runs the start section, works out the duration, and
      returns them as an `ActivityPlan`

As for an [`Event`](@ref), the name is built only when it is read.
"""
struct Activity <: ActiveElement
    name::Union{String, CallName}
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
    ActivityStop(activity, proc)

The stop event of an [`Activity`](@ref) that has started. `proc` runs the stop
section.
"""
struct ActivityStop <: ActiveElement
    activity::Activity
    proc::Function
end

Base.show(io::IO, stop::ActivityStop) = print(io, stop.activity, " stop")

# How an event is shown in the trace: an activity's two are told apart
_trace_name(element::ActiveElement) = string(element)
_trace_name(activity::Activity) = string(activity, " start")

"""
    _occur!(element)

Run an event, or the start or the stop of an activity. The start schedules the
stop.
"""
_occur!(event::Event) = event.proc()
_occur!(stop::ActivityStop) = stop.proc()
function _occur!(activity::Activity)
    plan = activity.start()
    plan isa ActivityPlan ||
        error("$activity can't start: return can't be used in its @start or " *
              "@duration section")
    duration = plan.duration
    duration isa Real && duration >= 0 ||
        throw(ArgumentError("the duration of $activity must be a number, 0 " *
                            "or more, got $duration"))
    schedule(Notice(current_time() + duration,
                    ActivityStop(activity, plan.stop)))
    return nothing
end

"""
    _activity_sections(body)

Split the body of an [`@activity`](@ref) into its start, duration and stop
expressions. The start and stop are `nothing` if they are left out. Throw an
`ArgumentError` for anything else in the body, or a section that is missing,
repeated or out of order.
"""
function _activity_sections(body::Expr)
    names = (Symbol("@start"), Symbol("@duration"), Symbol("@stop"))
    sections = Any[nothing, nothing, nothing]
    latest = 0
    has_duration = false
    for ex in body.args
        ex isa LineNumberNode && continue
        ndx = Meta.isexpr(ex, :macrocall) ? findfirst(==(ex.args[1]), names) :
                                            nothing
        isnothing(ndx) &&
            throw(ArgumentError("@activity: the body can only have @start, " *
                                "@duration and @stop sections, given $ex"))
        ndx > latest ||
            throw(ArgumentError("@activity: the sections must be @start, " *
                                "@duration and @stop, once each, in that order"))
        # The arguments are the macro's name, a line number and the section
        length(ex.args) == 3 ||
            throw(ArgumentError("@activity: $(names[ndx]) takes one " *
                                "expression or begin ... end block"))
        sections[ndx] = ex.args[3]
        latest = ndx
        has_duration |= ndx == 2
    end
    has_duration ||
        throw(ArgumentError("@activity: the body needs a @duration section"))
    return sections
end

"""
    @activity <sig> begin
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
activity has its own. `@start` and `@stop` can be left out. The duration is
worked out after the start section, and must be 0 or more.

An activity is made of two events, so it is started and stopped by the
simulation like any event: it can't wait for a [`Resource`](@ref) with
[`request`](@ref), or be interrupted. Use a [`@process`](@ref) for that. Don't
use `return` in the start section or the duration.

Positional, typed, default, slurped (`xs...`) and keyword arguments are
supported, as in [`@event`](@ref).

# Example
```julia
@activity service(customer, idle) begin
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
    start, duration, stop = _activity_sections(body)
    fname = string(f)   # Computed once, at macro expansion time
    # The stop section is a closure inside the start's, so it sees its variables
    quote
        $(esc(sig)) =
            Activity(CallName($fname, ($(argvals...),), ($(kwvals...),)),
                     () -> begin
                         $(esc(start))
                         ActivityPlan($(esc(duration)), () -> $(esc(stop)))
                     end)
    end
end
