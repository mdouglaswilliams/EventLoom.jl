# # Harbor Model
#
# An EventLoom.jl example of a harbor where ships arrive to be unloaded at a
# dock with **room for two ships** and **two cranes**. A ship alone at the
# dock uses both cranes and unloads twice as fast. When a second ship docks,
# they share the cranes, one each. Ships that find the dock full wait in a
# queue.
#
# It is based on example 4 of Edward C. Russell, *Building Simulation Models
# with SIMSCRIPT II.5* (CACI, 1999), with longer unloading times.
#
# The model shows how to change a process's timing from outside it: the
# harbor master `interrupt`s a ship that is unloading, changes the time it has
# left, and `resume`s it.
#
# ## The model
#
# | Parameter | Value |
# |---|---|
# | Dock | room for 2 ships, with 2 cranes |
# | Time between arrivals | Exponential, mean `MEAN_INTERARRIVAL_TIME = 4/3` days |
# | Unloading time with one crane | Uniform on [`MIN_UNLOADING_TIME`, `MAX_UNLOADING_TIME`] = [1.0, 2.5] days |
# | Length of the run | 80 days, ended by the `stop_sim` event |
# | Random seed | `SEED = 42`, so every run gives the same results |
#
# ## The processes and the harbor master
#
# 1. **`scheduler()`**, a process, starts a new `ship` after each exponential
#    time between arrivals, for as long as the run lasts.
# 2. **`ship(i)`**, a process, draws its unloading time with one crane and
#    asks the harbor master to dock. If the dock is full, it joins `queue` and
#    suspends itself until it's let in. It then unloads, leaves the dock, and
#    records its time in the harbor in `cycle_time`.
# 3. **`harbor_master(ship, action)`**, an ordinary function the ships call,
#    moves the cranes:
#    - A ship **arriving** at an empty dock gets both cranes, so its unloading
#      time is halved.
#    - A ship arriving when one ship is already docked takes a crane from it,
#      so the docked ship's remaining time is doubled.
#    - A ship **leaving** with no ships waiting gives its crane to the ship
#      still docked, so that ship's remaining time is halved.
#    - A ship leaving with ships waiting lets the first one in, which starts
#      unloading now with one crane.
#
# Each ship keeps its unloading time in its process store
# (`current_process_store!`), so the harbor master can change it before the
# ship starts unloading.
#
# ## Results
#
# After 80 days, `stop_sim` prints how many ships were unloaded, the minimum,
# maximum and average time a ship spent in the harbor (waiting and unloading),
# and the average and maximum number of ships waiting. It plots the history of
# the queue and stops the simulation.
#
# ## Running it
#
# The example needs Distributions and Plots. From the repository's root folder,
# in the package REPL (type `]`):
#
# ```
# pkg> activate --temp
# pkg> dev .
# pkg> add Distributions Plots
# ```
#
# Then, at the Julia prompt:
#
# ```julia
# include("examples/Harbor-Model.jl")
# ```
#
# To watch every ship's state change, remove the `#` before
# `current_trace!(true)` in `run_simulation`.

using EventLoom
# Not exported: the queues, the process store, and notices
using EventLoom: Queue, FifoQueue, enqueue!, dequeue!, add!, remove!
using EventLoom: current_process, current_process_store, current_process_store!,
                 process_store, process_store!, Notice
using Plots         # enables EventLoom's plot_history

using Distributions: Exponential, Uniform
using Random

EventLoom.greet()

const MEAN_INTERARRIVAL_TIME = 4.0 / 3.0 # days
const MIN_UNLOADING_TIME = 1.0 # days
const MAX_UNLOADING_TIME = 2.5 # days
const SEED = 42 # same results every run; change it for others

cycle_time = nothing

dock = nothing
queue = nothing

@process scheduler() begin
    dist = Exponential(MEAN_INTERARRIVAL_TIME)
    i = 1
    while true
        @schedule in 0.0 ship(i)
        work(rand(dist))
        i += 1
    end
end

@process ship(i::Integer) begin
    dist = Uniform(MIN_UNLOADING_TIME, MAX_UNLOADING_TIME)
    arrival_time = current_time()
    current_process_store!(:unloading_time, rand(dist))
    if !harbor_master(current_process(), :arriving)
        enqueue!(queue, current_process())
        suspend()
    end
    work(current_process_store(:unloading_time))
    remove!(dock, current_process())
    cycle_time[] = current_time() - arrival_time
    harbor_master(current_process(), :leaving)
    return nothing
end

function harbor_master(ship::Process, action::Symbol)
    if action == :arriving
        if length(dock) < 2
            # The dock is not full
            if isempty(dock)
                process_store!(ship,
                               :unloading_time,
                               process_store(ship, :unloading_time) / 2)
            else
                # The other ship now shares the cranes, so it takes twice as
                # long to finish (interrupt leaves notice.time as the time
                # remaining, and resume continues from now)
                other_ship = first(dock)
                notice = interrupt(other_ship)
                notice.time = 2 * notice.time
                resume(other_ship, notice)
            end
            add!(dock, ship)
            return true
        else
            # The dock is full
            return false
        end
    elseif action == :leaving
        if isempty(queue)
            if !isempty(dock)
                # The remaining ship gets both cranes, so it finishes in half
                # the time remaining
                other_ship = first(dock)
                notice = interrupt(other_ship)
                notice.time = notice.time / 2
                resume(other_ship, notice)
            end
        else
            next_ship = dequeue!(queue)
            enqueue!(dock, next_ship)
            resume(next_ship, Notice(0.0, next_ship))   # continue it now
        end
        return true
    else
        error("harbor_master: illegal action value $action")
    end
end

@event stop_sim() begin
    println("Harbor Model - report after $(current_time()) days - $(cycle_time.stats.n) ships unloaded")
    println("Minimum time in harbor (waiting and unloading) was $(cycle_time.stats.min)")
    println("Maximum time in harbor was $(cycle_time.stats.max)")
    println("Average time in harbor was $(cycle_time.stats.mean)")
    println("Average queue of ships waiting to be unloaded was $(queue.n.stats.mean)")
    println("Maximum queue of ships waiting to be unloaded was $(queue.n.stats.max)")
    plot_history(queue.n, title="Queue of Ships History")
    stop_simulation()
end

function run_simulation()
    Random.seed!(SEED)
    @simulation begin
        # current_trace!(true)
        global cycle_time = Var{Float64}(data=:tally)
        global dock = Queue{Process}()
        global queue = FifoQueue{Process}()
        @schedule at 0.0 scheduler()
        @schedule at 80.0 stop_sim()
        start_simulation()
    end
end

run_simulation()
