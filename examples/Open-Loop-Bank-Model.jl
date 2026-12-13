# # Open-Loop Bank Model
#
# An EventLoom.jl example of an **open-loop**, Monte Carlo simulation. It asks
# how many tellers a bank would need for **no customer ever to wait**. The
# tellers are an unlimited `Resource`, so every customer is served on arrival,
# and the number of tellers busy at once shows how many were needed. The model
# is open-loop because nothing is fed back: the number of tellers in use is
# measured, but it never affects the arrivals or the service.
#
# One run gives one answer, which depends on its random times. The model is
# therefore run many times, each with its own random numbers, and the
# statistics are gathered over the runs.
#
# ## The model
#
# | Parameter | Value |
# |---|---|
# | Tellers | Unlimited, `Resource("tellers")` |
# | Time between arrivals | Exponential, mean `MEAN_INTERARRIVAL_TIME = 4.0` |
# | Service time | Uniform on [`MIN_SERVICE_TIME`, `MAX_SERVICE_TIME`] = [2.0, 10.0] |
# | Runs | `n1 = 10_000`, set by `run_simulation(10_000, 100)` at the end |
# | Customers in each run | `n2 = 100`, set by the same call |
#
# ## The processes
#
# 1. **`generator(n)`** starts `n` customers, one at a time, with an
#    exponential time between them. It doesn't wait after the last one, so the
#    run ends when the last customer leaves.
# 2. **`customer(i)`** takes a teller with `@with_resource tellers`, never
#    waiting, works for a uniform service time, and gives the teller back.
#
# ## Random numbers
#
# The generator and each customer have their own random number generator,
# seeded from the run number, a number for the kind of process
# (`GENERATOR_RNG` or `CUSTOMER_RNG`) and, for a customer, its number `i`. The
# runs therefore differ from each other, but the whole example gives the same
# results every time. A customer's service time also doesn't depend on the
# order in which other processes draw their random numbers.
#
# ## Nested simulations
#
# Each run has its own `@simulation`, inside an outer one that holds the two
# variables gathered over the runs. Both are tallies, with one value per run:
#
# - **`avg_tellers`:** the average number of tellers busy, weighted by time;
# - **`max_tellers`:** the most tellers busy at once, which is the number
#   needed for no customer to wait in that run.
#
# ## Results
#
# After the last run, the model prints the statistics of both variables and
# plots a histogram of each. On average about 1.5 tellers are busy, which is
# the mean service time divided by the mean time between arrivals, 6.0 / 4.0.
# The most busy at once averages about 5.9 and ranges from 4 to 12 over the
# 10,000 runs, so never making anyone wait takes far more tellers than the
# average suggests.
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
# include("examples/Open-Loop-Bank-Model.jl")
# ```
#
# The 10,000 runs take around 20 seconds. For a quicker look, lower the first
# number in the last line of the file.

using EventLoom
using Plots         # enables EventLoom's plot_history

using Distributions: Exponential, Uniform
using Random

EventLoom.greet()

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
        @schedule now customer(i)
        # We don't want to wait after the last customer, which could extend the
        # simulation time past the last customer leaving.
        if i < n
            work(rand(rng, dist))
        end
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
    @assert n1 > 0 && n2 > 0
    println("EventLoom Open Loop Processing Example")
    println("Number of runs = $n1, number of customers = $n2")
    println("Single Queue Teller Bank Model")
    @simulation begin
        avg_tellers = Variable{Float64}(data=:tally, history=true)
        max_tellers = Variable{Int64}(data=:tally, history=true)
        for i = 1:n1
            global run_number = i
            @simulation begin
                global tellers = Resource("tellers")
                @schedule at 0.0 generator(n2)
                start_simulation()
                avg_tellers.value = tellers.allocated.stats.mean
                max_tellers.value = tellers.allocated.stats.max
            end
        end
        print_stats(avg_tellers, title="Average Tellers Statistics")
        plot_history(avg_tellers, title="Average Tellers History")
        print_stats(max_tellers, title="Maximum Tellers Statistics")
        plot_history(max_tellers, title="Maximum Tellers History")
    end
end

run_simulation(10_000, 100)
