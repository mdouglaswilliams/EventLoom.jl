# # Activity-Based Bank Model
#
# An EventLoom.jl example of a bank with **two tellers** and a **single queue**,
# built from activities only. An activity is something that takes time, with a
# start, a duration and a stop. The model keeps track of which tellers are idle
# and who is waiting itself, without a `Resource`. Compare
# `Event-Based-Bank-Model.jl`, which needs four events for the same bank and
# gives the same results.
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
# ## The activities
#
# Two things take time in the bank, and each is an activity:
#
# 1. **`arrival(i, n)`** is the time from the arrival of customer `i` to the
#    next one. At its start the customer goes to a teller, if one is idle, or
#    joins `teller_queue`. It lasts an exponential time, and its stop starts the
#    next `arrival`, until `n` customers have arrived.
# 2. **`service(customer)`** is the time a customer spends with a teller. Its
#    start takes an idle teller, and it lasts a uniform service time. At its
#    stop the teller is idle again, and serves the first customer in the queue
#    if anyone is waiting.
#
# The variable `teller` is set at the start of a `service` and used at its stop,
# so the model doesn't need to record who is serving whom.
#
# A `service` is scheduled with `@schedule immediate`, so it starts before
# anything else that is due at the same time could take the teller.
#
# ## Results
#
# When every customer has left, the model prints the statistics of the queue
# length, weighted by time, and plots its history.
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
# include("examples/Activity-Based-Bank-Model.jl")
# ```

using EventLoom
using EventLoom: FifoQueue, enqueue!, dequeue!  # queues aren't exported
using Plots         # enables EventLoom's plot_history

using Distributions: Exponential, Uniform
using Random

EventLoom.greet()

const N_TELLERS = 2
const MEAN_INTERARRIVAL_TIME = 4.0
const MIN_SERVICE_TIME = 2.0
const MAX_SERVICE_TIME = 10.0
const SEED = 42                # same results every run; change it for others

idle_tellers = nothing         # the numbers of the tellers who are idle
teller_queue = nothing         # the numbers of the customers who are waiting

interarrival_dist = Exponential(MEAN_INTERARRIVAL_TIME)
service_dist = Uniform(MIN_SERVICE_TIME, MAX_SERVICE_TIME)

"Customer i arrives, and some time later the next one does."
@activity arrival(i::Integer, n::Integer) begin
    @start begin
        if isempty(idle_tellers)
            enqueue!(teller_queue, i)
        else
            @schedule immediate service(i)
        end
    end
    @duration i < n ? rand(interarrival_dist) : 0.0     # nobody follows the last
    @stop begin
        if i < n
            @schedule now arrival(i + 1, n)
        end
    end
end

"A teller serves a customer, who then leaves."
@activity service(customer::Integer) begin
    @start begin
        teller = popfirst!(idle_tellers)
    end
    @duration rand(service_dist)
    @stop begin
        push!(idle_tellers, teller)
        if !isempty(teller_queue)
            @schedule immediate service(dequeue!(teller_queue))
        end
    end
end

"Run the simulation."
function run_simulation(n::Integer)
    @assert n > 0
    Random.seed!(SEED)
    println("EventLoom.jl Activity-Based Discrete-Event Simulation Example")
    println("$N_TELLERS-Teller, Single-Queue Bank Model")
    println("  Inter-arrival time = Exponential($MEAN_INTERARRIVAL_TIME)")
    println("  Service time = Uniform($MIN_SERVICE_TIME, $MAX_SERVICE_TIME)")
    println("  Number of customers = $n")
    @simulation begin
        global idle_tellers = collect(1:N_TELLERS)
        global teller_queue = FifoQueue{Int}()
        @schedule at 0.0 arrival(1, n)
        start_simulation()
        print_stats(teller_queue.n, title="Teller Queue Length Statistics")
        plot_history(teller_queue.n, title="Teller Queue Length History")
    end
end

run_simulation(100)
