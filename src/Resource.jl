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

# Resources

"""
A process's request for units of a resource, while it waits in the queue.

# Fields
- `time::Float64`: when the process first asked
- `process::Process`: the process waiting
- `units::Int64`: the number of units it asked for
- `priority::Float64`: its priority; higher ones are served first
- `granted::Bool`: true once it has been handed its units
- `recorded::Bool`: true once its wait is in the resource's `wait` variable
- `timer::Any`: the [`RequestTimer`](@ref) that ends its wait when its patience
      runs out, or nothing. It is nothing while the request isn't in the queue
- `gave_up::Bool`: true once its patience has run out
"""
mutable struct Allocation
    time::Float64
    process::Process
    units::Int64
    priority::Float64
    granted::Bool
    recorded::Bool
    timer::Any              # RequestTimer is defined later
    gave_up::Bool
end

Allocation(time::Float64, process::Process, units::Int64, priority::Float64) =
    Allocation(time, process, units, priority, false, false, nothing, false)

"""
Record in `wait`, once, the time since `queued.time`: the wait of a queued
request or a waiting activity, or a process's time in the system.
"""
function _record_wait!(wait::Variable{Float64}, queued)
    if !queued.recorded
        wait.value = current_time() - queued.time
        queued.recorded = true
    end
    return nothing
end

"""
    Resource(units::Int, name = "resource"; history = true)
    Resource(name = "resource"; history = true)

A resource with a fixed number of units, such as tellers in a bank, that
processes take, one or more at a time, with [`request`](@ref) or
[`@with_resource`](@ref) and give back with [`release`](@ref). Without
`units`, the resource is unlimited and never makes a process wait. `units`
must be at least 1.

Waiting processes are served by priority, highest first, and in the order they
asked among equal priorities; see [`request`](@ref). The resource keeps its
statistics in [`Variable`](@ref)s:

- `available`: the units free, weighted by time;
- `allocated`: the units in use, weighted by time, with a history;
- `queue_length`: the processes waiting, weighted by time, with a history;
- `wait`: one waiting time per request, with a history. A process still
  waiting when [`start_simulation`](@ref) returns has the time it has waited
  so far recorded then, so long waits aren't left out. So does one that was
  interrupted while it waited and hasn't been resumed. If the simulation is
  started again, that is replaced by the full wait;
- `abandoned`: one waiting time per process that gave up, because its `patience`
  ran out or it was cancelled in the queue, with a history. Its `stats.n` is the
  number that gave up. They aren't in `wait`.

An unlimited resource keeps statistics and a history for `allocated` only.

The histories keep every change of value, for [`plot_history`](@ref), so they
grow for as long as the simulation runs. Pass `history = false` to keep the
statistics only, which saves memory in long runs.

Create a new resource for each run of a model. Units still in use when a run ends
stay in use, so a process that asks for them in another simulation may wait
forever.
"""
mutable struct Resource
    name::String
    units::Int64
    available::Variable{Int64}
    allocated::Variable{Int64}
    queue_length::Variable{Int64}
    queue::Array{Allocation,1}
    interrupted::Array{Allocation,1}    # taken out of the queue by interrupt
    wait::Variable{Float64}
    abandoned::Variable{Float64}
    registered_in::Any      # the last Simulation whose `resources` it joined
    function Resource(units::Int64, name::String = "resource";
                      history::Bool = true)
        units >= 1 ||
            throw(ArgumentError("a resource needs at least 1 unit, got $units; " *
                                "use Resource(name) for an unlimited one"))
        new(name,
            units,
            Variable{Int64}(units),
            Variable{Int64}(0, history=history),
            Variable{Int64}(0, history=history),
            Array{Allocation,1}(undef, 0),
            Array{Allocation,1}(undef, 0),
            Variable{Float64}(data=:tally, history=history),
            Variable{Float64}(data=:tally, history=history),
            nothing)
    end
    function Resource(name::String = "resource"; history::Bool = true)
        new(name,
            typemax(Int64),
            Variable{Int64}(typemax(Int64), data=:none),
            Variable{Int64}(0, history=history),
            Variable{Int64}(0, data=:none),
            Array{Allocation,1}(undef, 0),
            Array{Allocation,1}(undef, 0),
            Variable{Float64}(data=:none),
            Variable{Float64}(data=:none),
            nothing)
    end
end

Base.show(io::IO, res::Resource) =
    print(io, "Resource $(res.name)")

# How the trace shows units of a resource: the number only if it isn't 1
_units_of(resource, units) =
    units == 1 ? string(resource) : "$units units of $resource"

"Allocate units of the resource to a process."
function allocate(resource::Resource, process::Process, units::Int64)
    if current_trace()
        @printf("%9.3f: %s acquired %s\n", current_time(),
                process, _units_of(resource, units))
    end
    if resource.available.value < typemax(Int64)
        decrement!(resource.available, units)
    end
    increment!(resource.allocated, units)
end

"""
Deallocate units of the resource. `releaser` is the process or event that
released it (shown in the trace), or `nothing`.
"""
function deallocate(resource::Resource,
                    releaser::Union{ActiveElement, Nothing}, units::Int64)
    if current_trace()
        @printf("%9.3f: %s released %s\n", current_time(),
                releaser, _units_of(resource, units))
    end
    if resource.available.value < typemax(Int64)
        increment!(resource.available, units)
    end
    decrement!(resource.allocated, units)
end

"""
    request(resource::Resource, units = 1; priority = 0, patience = Inf)

Take `units` units of the resource, all at once, for the current process. If
they aren't free, the process waits in the resource's queue until they are.
Return `true`, or `false` if the process gave up and has no units. Each request
that gets its units records its waiting time, which may be zero, in
`resource.wait`. Call it from a process only.

Waiting processes are served by `priority`, highest first, and in the order
they asked among equal priorities. The process at the front of the queue is
always served next: while it waits for the units it needs, those behind it
wait too, even if there are enough units for them, so a process that needs many
units isn't passed over for ever. A higher priority doesn't take units away
from a process that has them.

A process gives up once it has waited for `patience`, counted from when it first
asked. It leaves the queue, and the time it waited is recorded in
`resource.abandoned`. If the units are freed at that very time, it gets them.
With `patience = 0`, it takes the units only if it can have them at once.

Throws an `ArgumentError` if `units` is less than 1 or more than the resource
has, or if `patience` is negative.

A waiting process can be taken out of the queue with [`interrupt`](@ref);
when it is resumed, it asks again, or gives up if its patience has run out
meanwhile. [`cancel`](@ref) takes it out for good.
"""
function request(resource::Resource, units::Integer = 1; priority::Real = 0,
                 patience::Real = Inf)
    process = current_process()
    isnothing(process) &&
        error("request must be called within a process")
    1 <= units <= resource.units ||
        throw(ArgumentError("can't request $units units of $resource: ask for " *
                            "1 to $(resource.units)"))
    isnan(priority) && throw(ArgumentError("the priority can't be NaN"))
    patience >= 0 ||
        throw(ArgumentError("the patience must be 0 or more, got $patience"))
    units = Int64(units)
    priority = Float64(priority)
    if _can_take(resource, units, priority)
        allocate(resource, process, units)
        resource.wait.value = 0.0
        return true
    end
    sim = _sim()
    queued = Allocation(current_time(), process, units, priority)
    deadline = queued.time + Float64(patience)
    if iszero(patience)
        _record_abandoned!(resource, queued)
        return false
    end
    while true
        process_state!(process, :delayed)
        _enqueue!(resource.queue, queued)
        increment!(resource.queue_length, 1)
        _register!(sim, resource)            # so the run can find it at the end
        if deadline < Inf
            queued.timer = RequestTimer(resource, queued)
            schedule(sim, Notice(deadline, queued.timer))
        end
        yieldto(sim.control_task)
        # Cancelled after it was handed its units: give them back, as nothing
        # else will
        process.cancelling && queued.granted && release(resource, units)
        _check_cancelled(process)
        queued.granted && return true        # _serve_queue! handed it its units
        queued.gave_up && return false
        # Interrupted while waiting, then resumed: take the units if it can, or
        # wait again behind the others with its priority, unless it is too late
        filter!(q -> q !== queued, resource.interrupted)
        if sim.time <= deadline && _can_take(resource, units, priority)
            allocate(resource, process, units)
            _record_wait!(resource.wait, queued)
            return true
        elseif sim.time >= deadline
            _record_abandoned!(resource, queued)
            return false
        end
    end
end

"""
    _can_take(resource::Resource, units::Int64, priority::Float64)

Return `true` if a new request can be met at once: the units are free, and no
process is waiting that would be served before it.
"""
_can_take(resource::Resource, units::Int64, priority::Float64) =
    resource.available.value >= units &&
    (isempty(resource.queue) || priority > first(resource.queue).priority)

"Add a request to a queue, behind those with the same or a higher priority."
function _enqueue!(queue::Vector{Allocation}, queued::Allocation)
    # From the back, so it takes no time when all the priorities are the same
    i = length(queue)
    while i > 0 && queue[i].priority < queued.priority
        i -= 1
    end
    insert!(queue, i + 1, queued)
    return nothing
end

"Take the request at `ndx` out of the resource's queue, and return it."
function _remove_queued!(resource::Resource, ndx::Integer)
    queued = resource.queue[ndx]
    deleteat!(resource.queue, ndx)
    queued.timer = nothing              # its timer is now stale, and skipped
    decrement!(resource.queue_length, 1)
    return queued
end

"Record the wait of a request that its process gave up."
function _record_abandoned!(resource::Resource, queued::Allocation)
    if current_trace()
        @printf("%9.3f: %s gave up on %s\n", current_time(), queued.process,
                _units_of(resource, queued.units))
    end
    resource.abandoned.value = current_time() - queued.time
    return nothing
end

"""
    RequestTimer(resource, queued)

An element on the future event list at the time when the patience of `queued`, a
request in the queue of `resource`, runs out. It is stale, and skipped, once the
request has left the queue, so it doesn't keep a run going.
"""
mutable struct RequestTimer <: ActiveElement
    const resource::Resource
    const queued::Allocation
end

_is_live(timer::RequestTimer) = timer.queued.timer === timer

"""
    _end_patience!(sim::Simulation)

Make the first process whose patience has run out give up its request, and
continue now. Return `false` if there is none.

The main loop calls it when nothing else is due at the current time, so a process
whose units are freed at that very time gets them.
"""
function _end_patience!(sim::Simulation)
    while !isempty(sim.expired)
        timer = popfirst!(sim.expired)
        _is_live(timer) || continue
        resource, queued = timer.resource, timer.queued
        _remove_queued!(resource, findfirst(q -> q === queued, resource.queue))
        queued.gave_up = true
        _record_abandoned!(resource, queued)
        schedule_now(sim, queued.process.notice)
        # It may have been holding up processes that need fewer units
        _serve_queue!(resource)
        return true
    end
    return false
end

"""
    _serve_queue!(resource::Resource)

Hand units to the processes at the front of the queue, which continue now, for
as long as there are enough for the first one.
"""
function _serve_queue!(resource::Resource)
    while !isempty(resource.queue) &&
          resource.available.value >= first(resource.queue).units
        queued = _remove_queued!(resource, 1)
        # Record every wait, including zero waits, as request does (unless the
        # end of an earlier run recorded it already)
        _record_wait!(resource.wait, queued)
        queued.granted = true
        allocate(resource, queued.process, queued.units)
        schedule_now(queued.process.notice)
    end
    return nothing
end

"""
    _register!(sim::Simulation, resource::Resource)

Add `resource` to `sim.resources`, the resources that have had processes
queued, unless it is already there.
"""
function _register!(sim::Simulation, resource::Resource)
    # Usually it is already in the current simulation's set: skip the hashing
    if resource.registered_in !== sim
        push!(sim.resources, resource)
        resource.registered_in = sim
    end
    return nothing
end

"""
    _leave_queue!(sim::Simulation, process::Process; abandon = false)

Take `process` out of the queue of whichever of `sim`'s resources it is waiting
for, for [`interrupt`](@ref) and [`cancel`](@ref). Record its wait as abandoned
if `abandon` is true, and otherwise keep its request in the resource's
`interrupted` list until it is resumed. Return `true` if it was found.
"""
function _leave_queue!(sim::Simulation, process::Process; abandon::Bool = false)
    for resource in sim.resources
        ndx = findfirst(queued -> queued.process === process, resource.queue)
        if !isnothing(ndx)
            queued = _remove_queued!(resource, ndx)
            abandon ? _record_abandoned!(resource, queued) :
                      push!(resource.interrupted, queued)
            # It may have been holding up processes that need fewer units
            _serve_queue!(resource)
            return true
        end
    end
    return false
end

"""
    _abandon_interrupted!(sim::Simulation, process::Process)

Record the wait of `process` as abandoned if it was interrupted in the queue of
one of `sim`'s resources and hasn't asked again, for [`cancel`](@ref).
"""
function _abandon_interrupted!(sim::Simulation, process::Process)
    for resource in sim.resources
        ndx = findfirst(queued -> queued.process === process,
                        resource.interrupted)
        if !isnothing(ndx)
            _record_abandoned!(resource, resource.interrupted[ndx])
            deleteat!(resource.interrupted, ndx)
            return nothing
        end
    end
    return nothing
end

"""
    PendingWaits

The waits recorded in `wait`, a variable of a resource or of the statistics of
activities or processes, at the end of a run for `queued`: the requests or
activities that were still waiting, or the processes still in the system, with
the value, statistics and history length the variable had before, so
[`_retract_pending_waits!`](@ref) can take them out again. `recorded_in` is the statistics object they were recorded in,
which [`reset_stats!`](@ref) replaces.
"""
struct PendingWaits
    wait::Variable{Float64}
    queued::Union{Vector{Allocation}, Vector{WaitingActivity}, Vector{Visit}}
    waits::Vector{Float64}
    value::Float64
    stats::TalliedStats{Float64}
    history_length::Int
    recorded_in::TalliedStats{Float64}
end

"""
    _record_pending_waits!(sim::Simulation)

At the end of a run, record in each resource's `wait` the time waited so far
by the processes still in its queue, or interrupted while they were in it, so
the statistics include them. Do the same
for the activities still waiting, and the times of the processes still in the
system, that have statistics. If the run continues, [`_retract_pending_waits!`](@ref) takes them out again.
"""
function _record_pending_waits!(sim::Simulation)
    for resource in sim.resources
        _record_pending_waits!(sim, resource.wait,
                               vcat(resource.queue, resource.interrupted))
    end
    for (stats, waiting) in _waiting_by_stats(sim)
        _record_pending_waits!(sim, stats.wait, waiting)
    end
    for (stats, visits) in _visits_by_stats(sim)
        _record_pending_waits!(sim, stats.time_in_system, visits)
    end
    return nothing
end

function _record_pending_waits!(sim::Simulation, wait::Variable{Float64}, queue)
    queued = filter(q -> !q.recorded, queue)
    isempty(queued) && return nothing
    history = wait.history
    pending = PendingWaits(wait, queued,
                           [sim.time - q.time for q in queued],
                           wait.value, copy(wait.stats),
                           isnothing(history) ? 0 : length(history.data),
                           wait.stats)
    foreach(q -> _record_wait!(wait, q), queued)
    push!(sim.pending_waits, pending)
    return nothing
end

# Whether the wait ended between two runs. An activity only starts, and a
# process only ends, during one
_ended_wait(queued::Allocation) = queued.granted
_ended_wait(::Union{WaitingActivity, Visit}) = false

"""
    _retract_pending_waits!(sim::Simulation)

When a simulation is started again, take out the waits its last run recorded
for processes still queued or in the system and activities still waiting, so
each records its full wait when it gets a unit, starts or ends, or its longer wait so far when this run ends. The wait of a process given a
unit between the runs is already complete, and stays.

If the resource has recorded other waits since, in another simulation, its
waits are left as they are.
"""
function _retract_pending_waits!(sim::Simulation)
    for pending in sim.pending_waits
        wait = pending.wait
        stats = wait.stats
        if stats !== pending.recorded_in
            # Reset since, so there is nothing to take out
            foreach(q -> _ended_wait(q) || (q.recorded = false),
                    pending.queued)
            continue
        end
        stats.n == pending.stats.n + length(pending.queued) || continue
        _restore!(stats, pending.stats)
        history = wait.history
        isnothing(history) || resize!(history.data, pending.history_length)
        setfield!(wait, :value, pending.value)
        for (queued, waited) in zip(pending.queued, pending.waits)
            if _ended_wait(queued)
                wait.value = waited
            else
                queued.recorded = false
            end
        end
    end
    empty!(sim.pending_waits)
    return nothing
end

function reset_stats!(resource::Resource)
    foreach(reset_stats!, (resource.available, resource.allocated,
                           resource.queue_length, resource.wait,
                           resource.abandoned))
    # Waits recorded at the end of a run are gone, so they are to be recorded
    foreach(queued -> queued.recorded = false, resource.queue)
    foreach(queued -> queued.recorded = false, resource.interrupted)
    return resource
end

"""
    release(resource::Resource, units = 1)

Give back `units` units of the resource. Waiting processes that can now have
the units they need, in the order [`request`](@ref) describes, get them and
continue now. A process can give back the units it took a few at a time.

A resource doesn't keep track of which process has its units, so a process can
release units that another one took. That lets one process take a unit and another
give it back, but releasing units by mistake lets too many processes work at once,
and any error comes only later, from the process that releases last.

It can be called from a process or an event. Throws an `ArgumentError` if
`units` is less than 1 or more than the number allocated.
"""
function release(resource::Resource, units::Integer = 1)
    units >= 1 ||
        throw(ArgumentError("can't release $units units of $resource: " *
                            "release at least 1"))
    allocated = resource.allocated.value
    allocated > 0 ||
        throw(ArgumentError("$resource has no allocated units to release"))
    units <= allocated ||
        throw(ArgumentError("can't release $units units of $resource: only " *
                            "$allocated allocated"))
    notice = current_notice()
    deallocate(resource, isnothing(notice) ? nothing : notice.element,
               Int64(units))
    _serve_queue!(resource)
    return nothing
end

"""
    @with_resource resource begin
        body
    end
    @with_resource resource units priority=p patience=t begin
        body
    end

Take a unit of `resource`, or `units` of them, with [`request`](@ref), waiting
if they aren't free, run the body, and give them back with [`release`](@ref),
even if the body throws. `units`, `priority` and `patience` can each be left out.
Use it in a process.

Return the value of the body. With `patience`, the process gives up if it has to
wait longer than that: the body is skipped, `@with_resource` returns `nothing`,
and the process carries on after it.

# Example
```julia
@process customer(tellers) begin
    @with_resource tellers begin
        work(5.0)                    # served by a teller for 5 time units
    end
end

@process big_ship(cranes) begin
    @with_resource cranes 2 priority=1 begin
        work(8.0)                    # unloaded by 2 cranes, ahead of others
    end
end

@process busy_customer(tellers) begin
    served = @with_resource tellers patience=3.0 begin
        work(5.0)
        true
    end
    isnothing(served) && println("gave up after 3 time units")
end
```
"""
macro with_resource(resource, args...)
    usage = "@with_resource takes a resource, then optionally a number of " *
            "units, priority=p and patience=t, then a body"
    isempty(args) && throw(ArgumentError(usage))
    units, priority, patience = 1, 0, Inf
    for (i, arg) in enumerate(args[1:end-1])
        if Meta.isexpr(arg, :(=)) && arg.args[1] === :priority
            priority = arg.args[2]
        elseif Meta.isexpr(arg, :(=)) && arg.args[1] === :patience
            patience = arg.args[2]
        elseif i == 1 && !Meta.isexpr(arg, :(=))
            units = arg
        else
            throw(ArgumentError("$usage, given $arg"))
        end
    end
    quote
        let resource = $(esc(resource)), units = $(esc(units))
            if request(resource, units; priority = $(esc(priority)),
                       patience = $(esc(patience)))
                try
                    $(esc(args[end]))
                finally
                    release(resource, units)
                end
            end                              # nothing, if the process gave up
        end
    end
end
