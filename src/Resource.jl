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
# This is a simple resource implementation that only allows unit allocations
# and deallocations.

"""
A process's request for a unit of a resource, while it waits in the queue.

# Fields
- `time::Float64`: when the process first asked
- `process::Process`: the process waiting
- `granted::Bool`: true once [`release`](@ref) has handed it a unit
- `recorded::Bool`: true once its wait is in the resource's `wait` variable
"""
mutable struct Allocation
    time::Float64
    process::Process
    granted::Bool
    recorded::Bool
end

Allocation(time::Float64, process::Process) =
    Allocation(time, process, false, false)

"Record the wait of a queued request in `resource.wait`, once."
function _record_wait!(resource, queued::Allocation)
    if !queued.recorded
        resource.wait.value = current_time() - queued.time
        queued.recorded = true
    end
    return nothing
end

"""
    Resource(units::Int, name = "resource"; history = true)
    Resource(name = "resource"; history = true)

A resource with a fixed number of units, such as tellers in a bank, that
processes take one at a time with [`request`](@ref) or
[`@with_resource`](@ref) and give back with [`release`](@ref). Without
`units`, the resource is unlimited and never makes a process wait. `units`
must be at least 1.

Processes waiting for a unit are served in the order they asked. The resource
keeps its statistics in [`Variable`](@ref)s:

- `available`: the units free, weighted by time;
- `allocated`: the units in use, weighted by time, with a history;
- `queue_length`: the processes waiting, weighted by time, with a history;
- `wait`: one waiting time per request, with a history. A process still
  waiting when [`start_simulation`](@ref) returns has the time it has waited
  so far recorded then, so long waits aren't left out. If the simulation is
  started again, that is replaced by the full wait.

An unlimited resource keeps statistics and a history for `allocated` only.

The histories keep every change of value, for [`plot_history`](@ref), so they
grow for as long as the simulation runs. Pass `history = false` to keep the
statistics only, which saves memory in long runs.
"""
mutable struct Resource
    name::String
    units::Int64
    available::Variable{Int64}
    allocated::Variable{Int64}
    queue_length::Variable{Int64}
    queue::Array{Allocation,1}
    wait::Variable{Float64}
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
            Variable{Float64}(data=:none),
            nothing)
    end
end

Base.show(io::IO, res::Resource) =
    print(io, "Resource $(res.name)")

"Allocate a unit of the resource to a process."
function allocate(resource::Resource, process::Process)
    if current_trace()
        @printf("%9.3f: %s acquired %s\n", current_time(),
                process, resource)
    end
    if resource.available.value < typemax(Int64)
        decrement!(resource.available, 1)
    end
    increment!(resource.allocated, 1)
end

"""
Deallocate a unit of the resource. `releaser` is the process or event that
released it (shown in the trace), or `nothing`.
"""
function deallocate(resource::Resource,
                    releaser::Union{ActiveElement, Nothing})
    if current_trace()
        @printf("%9.3f: %s released %s\n", current_time(),
                releaser, resource)
    end
    if resource.available.value < typemax(Int64)
        increment!(resource.available, 1)
    end
    decrement!(resource.allocated, 1)
end

"""
    request(resource::Resource)

Take a unit of the resource for the current process. If no unit is free, the
process waits in the resource's queue until [`release`](@ref) hands it one.
Each request records its waiting time, which may be zero, in `resource.wait`.
Call it from a process only.

A waiting process can be taken out of the queue with [`interrupt`](@ref);
when it is resumed, it asks again.
"""
function request(resource::Resource)
    process = current_process()
    isnothing(process) &&
        error("request must be called within a process")
    if resource.available.value > 0
        allocate(resource, process)
        resource.wait.value = 0.0
        return nothing
    end
    sim = _sim()
    queued = Allocation(current_time(), process)
    while true
        process_state!(process, :delayed)
        push!(resource.queue, queued)
        increment!(resource.queue_length, 1)
        _register!(sim, resource)            # so the run can find it at the end
        yieldto(sim.control_task)
        queued.granted && return nothing     # release handed it a unit
        # Interrupted while waiting, then resumed: take a free unit, or wait
        # again at the back of the queue
        if resource.available.value > 0
            allocate(resource, process)
            _record_wait!(resource, queued)
            return nothing
        end
    end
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
    _leave_queue!(sim::Simulation, process::Process)

Take `process` out of the queue of whichever of `sim`'s resources it is waiting
for, for [`interrupt`](@ref). Return `true` if it was found.
"""
function _leave_queue!(sim::Simulation, process::Process)
    for resource in sim.resources
        ndx = findfirst(queued -> queued.process === process, resource.queue)
        if !isnothing(ndx)
            deleteat!(resource.queue, ndx)
            decrement!(resource.queue_length, 1)
            return true
        end
    end
    return false
end

"""
    PendingWaits

The waits recorded in `resource.wait` at the end of a run for the requests
`queued`, which were still waiting, with the value, statistics and history
length the variable had before, so [`_retract_pending_waits!`](@ref) can take
them out again. `recorded_in` is the statistics object they were recorded in,
which [`reset_stats!`](@ref) replaces.
"""
struct PendingWaits
    resource::Resource
    queued::Vector{Allocation}
    waits::Vector{Float64}
    value::Float64
    stats::TalliedStats{Float64}
    history_length::Int
    recorded_in::TalliedStats{Float64}
end

"""
    _record_pending_waits!(sim::Simulation)

At the end of a run, record in each resource's `wait` the time waited so far
by the processes still in its queue, so the statistics include them. If the
run continues, [`_retract_pending_waits!`](@ref) takes them out again.
"""
function _record_pending_waits!(sim::Simulation)
    for resource in sim.resources
        queued = filter(q -> !q.recorded, resource.queue)
        isempty(queued) && continue
        wait = resource.wait
        history = wait.history
        pending = PendingWaits(resource, queued,
                               [sim.time - q.time for q in queued],
                               wait.value, copy(wait.stats),
                               isnothing(history) ? 0 : length(history.data),
                               wait.stats)
        foreach(q -> _record_wait!(resource, q), queued)
        push!(sim.pending_waits, pending)
    end
    return nothing
end

"""
    _retract_pending_waits!(sim::Simulation)

When a simulation is started again, take out the waits its last run recorded
for processes still queued, so each records its full wait when it gets a unit,
or its longer wait so far when this run ends. The wait of a process given a
unit between the runs is already complete, and stays.

If the resource has recorded other waits since, in another simulation, its
waits are left as they are.
"""
function _retract_pending_waits!(sim::Simulation)
    for pending in sim.pending_waits
        wait = pending.resource.wait
        stats = wait.stats
        if stats !== pending.recorded_in
            # Reset since, so there is nothing to take out
            foreach(q -> q.granted || (q.recorded = false), pending.queued)
            continue
        end
        stats.n == pending.stats.n + length(pending.queued) || continue
        _restore!(stats, pending.stats)
        history = wait.history
        isnothing(history) || resize!(history.data, pending.history_length)
        setfield!(wait, :value, pending.value)
        for (queued, waited) in zip(pending.queued, pending.waits)
            if queued.granted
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
                           resource.queue_length, resource.wait))
    # Waits recorded at the end of a run are gone, so they are to be recorded
    foreach(queued -> queued.recorded = false, resource.queue)
    return resource
end

"""
    release(resource::Resource)

Give back a unit of the resource. If processes are waiting for it, the unit
goes to the one that has waited longest, which continues now.

It can be called from a process or an event. Throws an `ArgumentError` if no
units of the resource are allocated.
"""
function release(resource::Resource)
    resource.allocated.value > 0 ||
        throw(ArgumentError("$resource has no allocated units to release"))
    notice = current_notice()
    deallocate(resource, isnothing(notice) ? nothing : notice.element)
    if length(resource.queue) > 0
        queued = popfirst!(resource.queue)
        # Record every wait, including zero waits, as request does (unless the
        # end of an earlier run recorded it already)
        _record_wait!(resource, queued)
        queued.granted = true
        decrement!(resource.queue_length, 1)
        allocate(resource, queued.process)
        schedule_now(queued.process.notice)
    end
end

"""
    @with_resource resource begin
        body
    end

Take a unit of `resource` with [`request`](@ref), waiting if none is free, run
the body, and give the unit back with [`release`](@ref), even if the body
throws. Use it in a process.

# Example
```julia
@process customer(tellers) begin
    @with_resource tellers begin
        work(5.0)                    # served by a teller for 5 time units
    end
end
```
"""
macro with_resource(resource, body)
    quote
        request($(esc(resource)))
        try
            $(esc(body))
        finally
            release($(esc(resource)))
        end
    end
end
