# # Harbor Model with Messages
#
# An EventLoom.jl example of a harbor where ships arrive to be unloaded at a
# dock with **room for two ships** and **two cranes**. A ship alone at the
# dock uses both cranes and unloads twice as fast. When a second ship docks,
# they share the cranes, one each. Ships that find the dock full wait in a
# queue.
#
# It is the model of Harbor-Model.jl, written with messages between processes
# instead of `interrupt`, `resume` and `suspend`. The harbor master is a
# process that ships send `arrive()` and `leave()` to, and it gives each ship
# its cranes with a `cranes(n)` message. A ship works as the
# `project-development` process of the Racket software development model does
# with its staff: it keeps track of the work it has left, and waits in an
# `@select` for either a change of cranes or, with `@else`, the time it needs
# to finish with the cranes it has.
#
# The harbor is based on example 4 of Edward C. Russell, *Building Simulation
# Models with SIMSCRIPT II.5* (CACI, 1999), with longer unloading times.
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
# ## The processes and messages
#
# 1. **`scheduler()`** starts a new `ship` after each exponential time
#    between arrivals, for as long as the run lasts.
# 2. **`ship(i)`** draws its unloading time with one crane, its work, and
#    sends `arrive()` to the harbor master. It then accepts `cranes(n)`, which
#    may mean waiting in the queue until there is room. While it has work
#    left, it waits in an `@select` that accepts another `cranes(n)`, and
#    first works out how much work it did with the cranes it had, or else, at
#    the time it would finish with them, finishes. It then records its time in
#    the harbor in `cycle_time` and sends `leave()`.
# 3. **`harbor_master()`** accepts `arrive()` and `leave()`, and sends the
#    changes of cranes that follow, `n` always 1 or 2:
#    - A ship **arriving** at an empty dock gets both cranes.
#    - A ship arriving when one ship is already docked gets one crane, and the
#      docked ship changes to one.
#    - A ship arriving at a full dock joins `queue`, without cranes.
#    - A ship **leaving** with no ships waiting gives its crane to the ship
#      still docked, which changes to two.
#    - A ship leaving with ships waiting lets the first one in, with one crane.
#
# The harbor master can't send a ship a message inside the `@accept` body
# for that ship's `arrive()` or `leave()`, because the ship is waiting for the
# reply. So it notes the changes, and sends them after the `@accept`.
#
# It can't wait for ever on a docked ship that is itself sending `leave()` at
# that moment, either. A ship finishes only when the `@else` deadline of its
# `@select` comes, and EventLoom acts on that deadline only once nothing else
# is due at that time. So a `cranes(n)` sent at the same time is accepted
# first, and the ship then finds it has no work left.
#
# ## Results
#
# After 80 days, `stop_sim` prints how many ships were unloaded, the minimum,
# maximum and average time a ship spent in the harbor (waiting and unloading),
# and the average and maximum number of ships waiting. It plots the history of
# the queue and stops the simulation. The random numbers are drawn in the same
# order as in Harbor-Model.jl, so the results are the same.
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
# include("examples/Harbor-Model-Messages.jl")
# ```
#
# To watch every ship's state change, remove the `#` before
# `current_trace!(true)` in `run_simulation`.

using EventLoom
# Not exported: the queues
using EventLoom: FifoQueue, enqueue!, dequeue!
using Plots         # enables EventLoom's plot_history

using Distributions: Exponential, Uniform
using Random

EventLoom.greet()

const MEAN_INTERARRIVAL_TIME = 4.0 / 3.0 # days
const MIN_UNLOADING_TIME = 1.0 # days
const MAX_UNLOADING_TIME = 2.5 # days
const SEED = 42 # same results every run; change it for others

cycle_time = nothing

master = nothing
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
    work_left = rand(dist)          # in days with one crane
    @send master arrive()
    # Docked: wait here in the queue if the dock is full
    cranes = @accept caller cranes(n) begin n end
    since = current_time()
    while work_left > 0.0
        @select begin
            @accept caller cranes(n) begin
                # The work done with the cranes it had
                work_left -= (current_time() - since) * cranes
                cranes = n
                since = current_time()
            end
            @else in work_left / cranes begin
                work_left = 0.0
            end
        end
    end
    cycle_time[] = current_time() - arrival_time
    @send master leave()
end

@process harbor_master() begin
    while true
        changes = Tuple{Process, Int}[]     # (ship, cranes) to send
        @select begin
            @accept ship arrive() begin
                if isempty(dock)
                    push!(dock, ship)
                    push!(changes, (ship, 2))
                elseif length(dock) == 1
                    # The docked ship shares the cranes with the new one
                    push!(changes, (first(dock), 1))
                    push!(dock, ship)
                    push!(changes, (ship, 1))
                else
                    enqueue!(queue, ship)   # it waits for a crane
                end
            end
            @accept ship leave() begin
                deleteat!(dock, findfirst(==(ship), dock))
                if !isempty(queue)
                    next_ship = dequeue!(queue)
                    push!(dock, next_ship)
                    push!(changes, (next_ship, 1))
                elseif !isempty(dock)
                    # The remaining ship gets both cranes
                    push!(changes, (first(dock), 2))
                end
            end
        end
        for (ship, n) in changes
            @send ship cranes(n)
        end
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
        global dock = Process[]
        global queue = FifoQueue{Process}()
        @schedule at 0.0 scheduler()
        # Each process has its own random numbers, split from those of the
        # code that makes it. Making the master after the scheduler leaves the
        # scheduler's, and so the ships', as in Harbor-Model.jl
        global master = @schedule now harbor_master()
        @schedule at 80.0 stop_sim()
        start_simulation()
    end
end

run_simulation()
