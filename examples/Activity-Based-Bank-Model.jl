# # Activity-Based Bank Model
#
# An EventLoom.jl example of a bank with **two tellers** and a **single queue**,
# built from activities only. An activity is something that takes time, with a
# start, a duration and a stop. It can also wait for a condition, so customers
# wait for a teller without a queue or a `Resource` in the model. Compare
# `Event-Based-Bank-Model.jl`, which needs four events and a queue for the same
# bank and gives the same results.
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
#    next one. Its start schedules the customer's `service` now. It lasts an
#    exponential time, and its stop starts the next `arrival`, until `n`
#    customers have arrived.
# 2. **`service(customer)`** is the time a customer spends with a teller. Its
#    condition, `@when !isempty(idle_tellers)`, makes it wait until a teller is
#    idle. Its start takes that teller, it lasts a uniform service time, and at
#    its stop the teller is idle again.
#
# When a teller becomes idle, the service that has waited longest starts, so
# customers are served in the order they arrived. Services start one at a time,
# so two can't take the same teller.
#
# The variable `teller` is set at the start of a `service` and used at its stop,
# so the model doesn't need to record who is serving whom.
#
# ## Results
#
# EventLoom keeps no statistics of activities that wait, so the model counts the
# customers waiting in the variable `queue_length`. When every customer has left,
# it prints the statistics of the queue length, weighted by time, and plots its
# history. A customer who is served at once is counted too, but for no time. That
# doesn't change the mean, but shows as a spike in the plot.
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
queue_length = nothing         # the number of customers who are waiting

interarrival_dist = Exponential(MEAN_INTERARRIVAL_TIME)
service_dist = Uniform(MIN_SERVICE_TIME, MAX_SERVICE_TIME)

"Customer i arrives, and some time later the next one does."
@activity arrival(i::Integer, n::Integer) begin
    @start begin
        increment!(queue_length, 1)
        @schedule now service(i)
    end
    @duration i < n ? rand(interarrival_dist) : 0.0     # nobody follows the last
    @stop begin
        if i < n
            @schedule now arrival(i + 1, n)
        end
    end
end

"A customer waits for an idle teller, is served, and leaves."
@activity service(customer::Integer) begin
    @when !isempty(idle_tellers)
    @start begin
        decrement!(queue_length, 1)
        teller = popfirst!(idle_tellers)
    end
    @duration rand(service_dist)
    @stop push!(idle_tellers, teller)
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
        global queue_length = Variable(0, history=true)
        @schedule at 0.0 arrival(1, n)
        start_simulation()
        print_stats(queue_length, title="Teller Queue Length Statistics")
        plot_history(queue_length, title="Teller Queue Length History")
    end
end

run_simulation(100)
