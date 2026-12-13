# # Mixed Event- and Process-Based Bank Model
#
# An EventLoom.jl example of a bank with **two tellers** and a **single queue**,
# built from both events and processes. Arrivals take no time, so they are
# events. Customers wait and are served over time, so they are processes, and
# the tellers are a `Resource`. It is the same bank as
# `Event-Based-Bank-Model.jl` and `Process-Based-Bank-Model.jl`, using each
# kind of building block where it fits best.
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
# ## The event and the process
#
# 1. **`generate(i, n)`**, an event, starts customer `i` now and schedules the
#    next `generate` after an exponential time, until `n` customers have
#    arrived.
# 2. **`customer(i)`**, a process, takes a teller with `@with_resource
#    tellers`, waiting in the queue if both are busy, works for a uniform
#    service time, and gives the teller back.
#
# ## Results
#
# When every customer has left, the model prints statistics from the `tellers`
# resource:
#
# - **allocation:** how many tellers were busy, weighted by time;
# - **queue length:** how many customers were waiting, weighted by time, with a
#   plot of its history.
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
# include("examples/Mixed-Bank-Model.jl")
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

generator_dist = Exponential(MEAN_INTERARRIVAL_TIME)

"Generate the ith customer and schedule the next arrival."
@event generate(i::Integer, n::Integer) begin
    @schedule now customer(i)
    if i < n
        @schedule in rand(generator_dist) generate(i + 1, n)
    end
end

"The ith customer into the system."
@process customer(i::Integer) begin
    dist = Uniform(MIN_SERVICE_TIME, MAX_SERVICE_TIME)
    @with_resource tellers begin
        work(rand(dist))
    end
end

"Run the simulation."
function run_simulation(n::Integer)
    @assert n > 0
    Random.seed!(SEED)
    println("EventLoom.jl Mixed Event- and Process-Based Discrete-Event Simulation Example")
    println("$N_TELLERS-Teller, Single-Queue Bank Model")
    println("  Inter-arrival time = Exponential($MEAN_INTERARRIVAL_TIME)")
    println("  Service time = Uniform($MIN_SERVICE_TIME, $MAX_SERVICE_TIME)")
    println("  Number of customers = $n")
    @simulation begin
        global tellers = Resource(N_TELLERS, "tellers")
        @schedule at 0.0 generate(1, n)
        start_simulation()
        print_stats(tellers.allocated, title="Allocated Statistics")
        print_stats(tellers.queue_length, title="Queue Length Statistics")
        plot_history(tellers.queue_length, title="Queue Length History")
    end
end

run_simulation(100)
