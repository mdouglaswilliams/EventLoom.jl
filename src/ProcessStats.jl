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

# Statistics of processes

"""
    ProcessStats(name = "process"; history = true)

Statistics of the processes that name it in `@stats`, the first line of their
body (see [`@process`](@ref)). They are kept in [`Variable`](@ref)s:

- `in_system`: the processes that have started and not finished, weighted by
  time, with a history;
- `time_in_system`: one time per process, from its start to its finish, with a
  history.

A process counts from when it first runs until its body ends for any reason,
including an error, [`stop_simulation`](@ref) or [`cancel`](@ref). It still
counts while it is waiting, interrupted or suspended, so one that is interrupted
and never resumed stays in the system. To make a process leave, cancel it.

A process still in the system when [`start_simulation`](@ref) returns has its
time so far recorded then. If the simulation is started again, that is replaced
by the full time.

Several kinds of process can share one `ProcessStats`, and one kind can use
several, for example one for each type of customer. Create new ones for each run
of a model, unless you want the statistics of all the runs together.

The histories keep every change of value, for [`plot_history`](@ref), so they
grow for as long as the simulation runs. Pass `history = false` to keep the
statistics only, which saves memory in long runs.

# Example
```julia
@process customer(tellers, visits) begin
    @stats visits
    @with_resource tellers begin
        work(5.0)
    end
end

tellers = Resource(1, "teller")
visits = ProcessStats("customers")
@simulation begin
    @schedule at 0.0 customer(tellers, visits)
    @schedule at 1.0 customer(tellers, visits)
    start_simulation()
end
print_stats(visits.time_in_system; title = "Time in the bank")
```
"""
struct ProcessStats
    name::String
    in_system::Variable{Int64}
    time_in_system::Variable{Float64}
    ProcessStats(name::AbstractString = "process"; history::Bool = true) =
        new(name,
            Variable{Int64}(0, history=history),
            Variable{Float64}(data=:tally, history=history))
end

Base.show(io::IO, stats::ProcessStats) =
    print(io, "ProcessStats $(stats.name)")

# A process in the system keeps the time it started, so its full time is
# recorded later; _retract_pending_waits! sees that the statistics were reset
function reset_stats!(stats::ProcessStats)
    foreach(reset_stats!, (stats.in_system, stats.time_in_system))
    return stats
end

"""
    Visit(stats, time)

The time a process spends in the system, from `time`, to record in `stats`, a
[`ProcessStats`](@ref).

# Other fields
- `seq::UInt64`: a number that puts visits in the order they began
- `recorded::Bool`: true once it is in the `time_in_system` of `stats`
"""
mutable struct Visit
    stats::ProcessStats
    time::Float64
    seq::UInt64
    recorded::Bool
end

Visit(stats::ProcessStats, time::Float64) =
    Visit(stats, time, _next_seq(), false)

"""
    _enter_system!(stats)

Begin to record the current process in `stats`, for the `@stats` line of a
[`@process`](@ref). Nothing is recorded if `stats` is `nothing`.
"""
_enter_system!(::Nothing) = nothing
_enter_system!(stats) =
    throw(ArgumentError("the @stats of $(current_process()) must be a " *
                        "ProcessStats or nothing, got $stats"))
function _enter_system!(stats::ProcessStats)
    sim = _sim()
    visit = Visit(stats, sim.time)
    sim.process.visit = visit
    push!(sim.visits, visit)
    increment!(stats.in_system, 1)
    return nothing
end

"Record that the current process, which is ending, leaves the system."
function _leave_system!()
    sim = _sim()
    visit = sim.process.visit
    isnothing(visit) && return nothing
    delete!(sim.visits, visit)
    decrement!(visit.stats.in_system, 1)
    _record_wait!(visit.stats.time_in_system, visit)
    return nothing
end

# The visits that haven't ended, by their statistics, in the order they began,
# so that the history is the same every run
_visits_by_stats(sim::Simulation) =
    _by_stats(sort!(collect(Visit, sim.visits); by = visit -> visit.seq))
