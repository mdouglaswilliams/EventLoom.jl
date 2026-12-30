# # Event-Based Bank Model
#
# An EventLoom.jl example of a bank with **two tellers** and a **single queue**,
# built from events only. The model keeps track of which tellers are busy and
# who is waiting itself, without processes or a `Resource`. Compare
# `Process-Based-Bank-Model.jl`, where EventLoom does that bookkeeping.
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
# ## The events
#
# Four events move each customer through the bank:
#
# 1. **`generate(i, n)`** creates customer `i`, schedules its `arrival` now, and
#    schedules the next `generate` after an exponential time, until `n`
#    customers have arrived.
# 2. **`arrival(customer)`** starts `service` now if a teller is free, and
#    otherwise puts the customer in `teller_queue`.
# 3. **`service(teller, customer)`** marks the teller as busy and schedules the
#    customer's `departure` after a uniform service time.
# 4. **`departure(teller, customer)`** frees the teller, or, if anyone is
#    waiting, starts serving the first customer in the queue now.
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
# include("examples/Event-Based-Bank-Model.jl")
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

"""
    Customer

Represents a customer in the system.

# Fields
- `id::Int64`: the id of the customer
"""
struct Customer
    id::Int64
    Customer(id::Int64) = new(id)
end

Base.show(io::IO, customer::Customer) =
    print(io, "Customer($(customer.id))")

"""
    Teller

Represents a teller.

# Fields
- `id::Int64`: the id of the teller
- `serving::Union{Customer, Nothing}`: the customer being served or nothing
"""
mutable struct Teller
    id::Int64
    serving::Union{Customer, Nothing}
    Teller(id::Int64) = new(id, nothing)
end

Base.show(io::IO, teller::Teller) =
    print(io, "Teller($(teller.id))")

tellers = nothing
teller_queue = nothing

"Return an available teller or nothing if all tellers are busy."
function available_teller()::Union{Teller, Nothing}
    for teller in tellers
        if isnothing(teller.serving)
            return teller
        end
    end
    return nothing
end

generator_dist = Exponential(MEAN_INTERARRIVAL_TIME)

"Generate the ith customer and schedule the next arrival."
@event generate(i::Integer, n::Integer) begin
    @schedule now arrival(Customer(i))
    if i < n
        @schedule in rand(generator_dist) generate(i + 1, n)
    end
end

"The ith customer arrival."
@event arrival(customer::Customer) begin
    teller = available_teller()
    if isnothing(teller)
        enqueue!(teller_queue, customer)
    else
        # Busy from now, not from when service runs, so that nothing else
        # due now can be given the same teller
        teller.serving = customer
        @schedule now service(teller, customer)
    end
end

"Teller begins servicing the ith customer."
@event service(teller::Teller, customer::Customer) begin
    dist = Uniform(MIN_SERVICE_TIME, MAX_SERVICE_TIME)
    teller.serving = customer
    @schedule in rand(dist) departure(teller, customer)
end

"Teller ends servicing the ith customer who immediately leaves."
@event departure(teller::Teller, customer::Customer) begin
    if isempty(teller_queue)
        teller.serving = nothing
    else
        next_customer = dequeue!(teller_queue)
        teller.serving = next_customer
        @schedule now service(teller, next_customer)
    end
end

"Run the simulation."
function run_simulation(n::Integer)
    @assert n > 0
    Random.seed!(SEED)
    println("EventLoom.jl Event-Based Discrete-Event Simulation Example")
    println("$N_TELLERS-Teller, Single-Queue Bank Model")
    println("  Inter-arrival time = Exponential($MEAN_INTERARRIVAL_TIME)")
    println("  Service time = Uniform($MIN_SERVICE_TIME, $MAX_SERVICE_TIME)")
    println("  Number of customers = $n")
    @simulation begin
        global tellers = [Teller(i) for i = 1:N_TELLERS]
        global teller_queue = FifoQueue{Customer}()
        @schedule at 0.0 generate(1, n)
        start_simulation()
        print_stats(teller_queue.n, title="Teller Queue Length Statistics")
        plot_history(teller_queue.n, title="Teller Queue Length History")
    end
end

run_simulation(100)
