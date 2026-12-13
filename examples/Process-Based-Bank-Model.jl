# # Process-Based Bank Model
#
# An EventLoom.jl example of a bank with **two tellers** and a **single queue**,
# built from processes. Each customer is a process that waits for a teller,
# is served and leaves, written as ordinary sequential code. The tellers are a
# `Resource`, so EventLoom keeps the queue and the statistics. Compare
# `Event-Based-Bank-Model.jl`, which does that bookkeeping by hand.
#
# ## The model
#
# | Parameter | Value |
# |---|---|
# | Tellers | `N_TELLERS = 2` |
# | Time between arrivals | Exponential, mean `MEAN_INTERARRIVAL_TIME = 4.0` |
# | Service time | Uniform on [`MIN_SERVICE_TIME`, `MAX_SERVICE_TIME`] = [2.0, 10.0] |
# | Customers | `n = 100`, set by `run_simulation(100)` at the end |
# | Random seed | `SEED = 42`, so every run gives the same results |
#
# ## The processes
#
# 1. **`generator(n)`** starts `n` customers, one at a time, with an
#    exponential time between them. It doesn't wait after the last one, so the
#    run ends when the last customer leaves.
# 2. **`customer(i)`** takes a teller with `@with_resource tellers`, waiting in
#    the queue if both are busy, works for a uniform service time, and gives
#    the teller back.
#
# ## Results
#
# When every customer has left, the model prints statistics from the `tellers`
# resource and from `visits`, a `ProcessStats` that each `customer` names in
# `@stats`:
#
# - **allocation:** how many tellers were busy, weighted by time;
# - **queue length:** how many customers were waiting, weighted by time, with a
#   plot of its history;
# - **wait time:** how long each customer waited for a teller, with a histogram;
# - **customers in the bank:** how many customers were waiting or being served,
#   weighted by time;
# - **time in the bank:** how long each customer stayed, from arriving to leaving.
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
# include("examples/Process-Based-Bank-Model.jl")
# ```

using EventLoom
using Plots         # enables EventLoom's plot_history

using Distributions: Exponential, Uniform
using Random

EventLoom.greet()

const N_TELLERS = 2
const MEAN_INTERARRIVAL_TIME = 4.0
const MIN_SERVICE_TIME = 2.0
const MAX_SERVICE_TIME = 10.0
const SEED = 42                # same results every run; change it for others

tellers = nothing
visits = nothing

"Process to generate n customers arriving into the system."
@process generator(n::Integer) begin
    dist = Exponential(MEAN_INTERARRIVAL_TIME)
    for i = 1:n
        @schedule now customer(i)
        # We don't want to wait after the last customer, which could extend the
        # simulation time past the last customer leaving.
        if i < n
            work(rand(dist))
        end
    end
end

"The ith customer into the system."
@process customer(i::Integer) begin
    @stats visits
    dist = Uniform(MIN_SERVICE_TIME, MAX_SERVICE_TIME)
    @with_resource tellers begin
        work(rand(dist))
    end
end

"Run the simulation for n customers."
function run_simulation(n::Integer)
    @assert n > 0
    Random.seed!(SEED)
    println("EventLoom.jl Process-Based Discrete-Event Simulation Example")
    println("$N_TELLERS-Teller, Single-Queue Bank Model")
    println("  Inter-arrival time = Exponential($MEAN_INTERARRIVAL_TIME)")
    println("  Service time = Uniform($MIN_SERVICE_TIME, $MAX_SERVICE_TIME)")
    println("  Number of customers = $n")
    @simulation begin
        global tellers = Resource(N_TELLERS, "tellers")
        global visits = ProcessStats("customers")
        @schedule at 0.0 generator(n)
        start_simulation()
        println("--- Simulation results after $(current_time()) minutes ---")
        print_stats(tellers.allocated, title="Teller Allocation Statistics")
        print_stats(tellers.queue_length, title="Teller Queue Length Statistics")
        plot_history(tellers.queue_length, title="Teller Queue Length History")
        print_stats(tellers.wait, title="Teller Queue Wait Time Statistics")
        plot_history(tellers.wait, title="Teller Queue Wait Time History")
        print_stats(visits.in_system, title="Customers in the Bank Statistics")
        print_stats(visits.time_in_system, title="Time in the Bank Statistics")
    end
end

run_simulation(100)
