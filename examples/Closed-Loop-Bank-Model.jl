# # Closed-Loop Bank Model
#
# An EventLoom.jl example of a **closed-loop**, Monte Carlo simulation. It asks
# how long customers wait, on average, in a bank with **two tellers** and a
# **single queue**. The model is closed-loop because the tellers feed back on
# the customers: when both are busy, the next customer has to wait, which
# delays that customer's service and everyone behind them. Compare
# `Open-Loop-Bank-Model.jl`, where the tellers are unlimited, nobody waits, and
# the model only measures how many tellers are in use.
#
# This isn't a closed queueing network, in which a fixed group of customers
# keeps coming back. Here new customers arrive from outside, at times that
# don't depend on the queue.
#
# One run gives one average wait, which depends on its random times. The model
# is therefore run many times, each with its own random numbers, and the
# statistics are gathered over the runs.
#
# ## The model
#
# | Parameter | Value |
# |---|---|
# | Tellers | `N_TELLERS = 2` |
# | Time between arrivals | Exponential, mean `MEAN_INTERARRIVAL_TIME = 4.0` |
# | Service time | Uniform on [`MIN_SERVICE_TIME`, `MAX_SERVICE_TIME`] = [2.0, 10.0] |
# | Runs | `n1 = 10_000`, set by `run_simulation(10_000, 100)` at the end |
# | Customers in each run | `n2 = 100`, set by the same call |
#
# ## The processes
#
# 1. **`generator(n)`** starts `n` customers, one at a time, waiting an
#    exponential time before each one.
# 2. **`customer(i)`** takes a teller with `@with_resource tellers`, waiting in
#    the queue if both are busy, works for a uniform service time, and gives
#    the teller back.
#
# ## Random numbers
#
# The generator and each customer have their own random number generator,
# seeded from the run number, a number for the kind of process
# (`GENERATOR_RNG` or `CUSTOMER_RNG`) and, for a customer, its number `i`. The
# runs therefore differ from each other, but the whole example gives the same
# results every time. A customer's service time also doesn't depend on how
# long anyone waits, so changing `N_TELLERS` compares the same customers with
# more or fewer tellers.
#
# ## Nested simulations
#
# Each run has its own `@simulation`, inside an outer one that holds
# **`avg_wait`**, the variable gathered over the runs. It is a tally, with one
# value per run: the average time that run's customers waited for a teller,
# counting those who didn't wait as 0.
#
# ## Results
#
# After the last run, the model prints the statistics of `avg_wait` and plots
# its histogram. The average wait is about 4.0, but it varies a lot from run
# to run, from 0.6 to 39.4 with a standard deviation of 2.6. A single run of
# 100 customers is therefore a poor guide to the average wait.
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
# include("examples/Closed-Loop-Bank-Model.jl")
# ```
#
# The 10,000 runs take around 20 seconds. For a quicker look, lower the first
# number in the last line of the file.

using EventLoom
using Plots         # enables EventLoom's plot_history

using Distributions: Exponential, Uniform
using Random

EventLoom.greet()

const N_TELLERS = 2
const MEAN_INTERARRIVAL_TIME = 4.0
const MIN_SERVICE_TIME = 2.0
const MAX_SERVICE_TIME = 10.0

run_number = 0
const GENERATOR_RNG = 1
const CUSTOMER_RNG = 2

"Process to generate n customers arriving into the system."
@process generator(n::Integer) begin
    rng = MersenneTwister(seed(run_number, GENERATOR_RNG))
    dist = Exponential(MEAN_INTERARRIVAL_TIME)
    for i = 1:n
        work(rand(rng, dist))
        @schedule now customer(i)
    end
end

"The ith customer into the system."
@process customer(i::Integer) begin
    rng = MersenneTwister(seed(run_number, CUSTOMER_RNG, i))
    dist = Uniform(MIN_SERVICE_TIME, MAX_SERVICE_TIME)
    @with_resource tellers begin
        work(rand(rng, dist))
    end
end

"Run the simulation n1 times, each with n2 customers."
function run_simulation(n1::Integer, n2::Integer)
    println("EventLoom Closed Loop Processing Example")
    println("Number of runs = $n1, number of customers = $n2")
    println("Single Queue, $N_TELLERS Teller Bank Model")
    @simulation begin
        avg_wait = Variable{Float64}(data=:tally, history=true)
        for i = 1:n1
            global run_number = i
            @simulation begin
                global tellers = Resource(N_TELLERS, "tellers")
                @schedule at 0.0 generator(n2)
                start_simulation()
                avg_wait.value = tellers.wait.stats.mean
            end
        end
        print_stats(avg_wait, title="Average Wait Statistics")
        plot_history(avg_wait, title="Average Wait History")
    end
end

run_simulation(10_000, 100)
