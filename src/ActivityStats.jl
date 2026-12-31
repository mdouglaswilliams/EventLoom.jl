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

# Statistics of activities

"""
    ActivityStats(name = "activity"; history = true)

Statistics of the activities that name it in their `@stats` section (see
[`@activity`](@ref)). They are kept in [`Variable`](@ref)s:

- `queue_length`: the activities waiting for their `@when` condition, weighted
  by time, with a history;
- `wait`: one waiting time per activity with a condition, with a history;
- `active`: the activities in progress, weighted by time, with a history.

An activity that can start at the time it is scheduled for has a wait of 0, and
isn't counted in `queue_length`. An activity still waiting when
[`start_simulation`](@ref) returns has the time it has waited so far recorded
then. If the simulation is started again, that is replaced by the full wait.

Several kinds of activity can share one `ActivityStats`, and one kind can use
several, for example one for each type of customer. Create new ones for each run
of a model, unless you want the statistics of all the runs together.

The histories keep every change of value, for [`plot_history`](@ref), so they
grow for as long as the simulation runs. Pass `history = false` to keep the
statistics only, which saves memory in long runs.

# Example
```julia
@activity service(customer, idle, line) begin
    @stats line
    @when !isempty(idle)
    @start teller = pop!(idle)
    @duration 2.0 + 8.0 * rand()
    @stop push!(idle, teller)
end

line = ActivityStats("service")
@simulation begin
    idle = ["Tom", "Sue"]
    for customer in ("Ann", "Bob", "Cy")
        @schedule at 0.0 service(customer, idle, line)
    end
    start_simulation()
end
print_stats(line.wait; title = "Wait time")
```
"""
struct ActivityStats
    name::String
    queue_length::Variable{Int64}
    wait::Variable{Float64}
    active::Variable{Int64}
    ActivityStats(name::AbstractString = "activity"; history::Bool = true) =
        new(name,
            Variable{Int64}(0, history=history),
            Variable{Float64}(data=:tally, history=history),
            Variable{Int64}(0, history=history))
end

Base.show(io::IO, stats::ActivityStats) =
    print(io, "ActivityStats $(stats.name)")

# An activity still waiting keeps its time, so its full wait is recorded later;
# _retract_pending_waits! sees that the statistics were reset
function reset_stats!(stats::ActivityStats)
    foreach(reset_stats!, (stats.queue_length, stats.wait, stats.active))
    return stats
end

# Record an activity as it starts and stops. There is nothing to do without
# statistics.
_record_start!(::Nothing) = nothing
_record_start!(stats::ActivityStats) = (increment!(stats.active, 1); nothing)
_record_stop!(::Nothing) = nothing
_record_stop!(stats::ActivityStats) = (decrement!(stats.active, 1); nothing)

"Count the activities that have just begun to wait in their queue lengths."
function _count_waiting!(list::Vector{WaitingActivity})
    # New ones are added at the end, so the ones already counted come first
    ndx = length(list)
    while ndx > 0 && !list[ndx].counted
        waiting = list[ndx]
        waiting.counted = true
        isnothing(waiting.stats) || increment!(waiting.stats.queue_length, 1)
        ndx -= 1
    end
    return nothing
end

"Record the wait of an activity that is about to start."
_record_end_of_wait!(::Nothing, ::WaitingActivity) = nothing
function _record_end_of_wait!(stats::ActivityStats, waiting::WaitingActivity)
    waiting.counted && decrement!(stats.queue_length, 1)
    _record_wait!(stats.wait, waiting)
    return nothing
end

# The waiting activities that are counted in a queue length, by their statistics
_waiting_by_stats(sim::Simulation) =
    _by_stats(filter(waiting -> waiting.counted && !isnothing(waiting.stats),
                     sim.waiting_activities))

"""
    _by_stats(items::Vector)

Group `items` by the object in their `stats` field, keeping their order.
"""
function _by_stats(items::Vector{T}) where {T}
    groups = IdDict{Any, Vector{T}}()
    for item in items
        push!(get!(() -> T[], groups, item.stats), item)
    end
    return groups
end
