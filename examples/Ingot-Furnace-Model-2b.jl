# # Ingot Furnace Model 2b: Adaptive Steps of at Most a Minute
#
# An EventLoom.jl example of **continuous simulation** with **adaptive
# integration steps that have a maximum**: ingots arrive at a furnace with seven
# soaking pits, and each one heats, by a differential equation, until it reaches
# its final temperature. Ingots arrive and leave at discrete times, while their
# temperatures change continuously in between.
#
# It is a port of `model-2b.rkt` in the Racket Simulation Collection. The model
# is the same as in `Ingot-Furnace-Model.jl` (`model-2.rkt`), but its adaptive
# steps are never longer than a minute, `MAX_STEP = 1/60` hours:
#
#     integration!(max_step = MAX_STEP)
#
# The steps are still adaptive, with the error of each kept within the
# tolerance, but none is longer than a minute. Compare
# `Ingot-Furnace-Model-2a.jl`, which takes fixed one-minute steps with no error
# control. Here the error control rarely shortens a step below a minute, so the
# results agree closely with both. As in `model-2b.rkt`, no ingot's temperature
# history is kept or plotted.
#
# ## The model
#
# | Parameter | Value |
# |---|---|
# | Pits | `N_PITS = 7` |
# | Furnace temperature | `FURNACE_TEMP = 1500.0` degrees, constant |
# | Time between arrivals | Exponential, mean `MEAN_INTERARRIVAL_TIME = 1.5` hours |
# | Initial temperature | Uniform on [100, 200] |
# | Heat coefficient | 0.07 + Normal(0.05, 0.01), per hour |
# | Final temperature | Uniform on [800, 1000] |
# | Length of the run | `END_TIME = 720.0` hours |
# | Random seed | `SEED = 42`, so every run gives the same results |
# | Longest integration step | `MAX_STEP = 1/60` hours, adaptive |
#
# An ingot in a pit heats at a rate proportional to how much cooler it is than
# the furnace:
#
#     dT/dt = (FURNACE_TEMP - T) * heat_coeff
#
# ## The processes
#
# 1. **`scheduler()`** starts ingots for ever, with an exponential time between
#    them.
# 2. **`ingot(i)`** takes a pit with `@with_resource pits`, waiting in the queue
#    if all are in use. Its temperature, `temp`, is a continuous variable:
#    `@work_continuously` integrates it until it reaches the final temperature,
#    and the ingot then gives the pit back and leaves.
#
# The event **`end_of_run()`**, at `END_TIME`, prints the report and stops the
# simulation, which would otherwise never end.
#
# ## Results
#
# The report gives the number of ingots that left the furnace, and statistics of:
#
# - **wait time:** how long each ingot waited for a pit;
# - **heat time:** how long each ingot was in a pit;
# - **leaving temperature:** each ingot's temperature when it left, with a
#   histogram;
# - **ingots in the furnace:** how many pits were in use, weighted by time, with
#   a plot of its history.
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
# include("examples/Ingot-Furnace-Model-2b.jl")
# ```

using EventLoom
using Plots         # enables EventLoom's plot_history

using Distributions: Exponential, Normal, Uniform
using Random

EventLoom.greet()

const N_PITS = 7
const FURNACE_TEMP = 1500.0
const END_TIME = 720.0         # hours
const MEAN_INTERARRIVAL_TIME = 1.5
const SEED = 42                # same results every run; change it for others
const MAX_STEP = 1 / 60        # hours: no step is longer than a minute

pits = nothing
total_ingots = nothing
wait_time = nothing
heat_time = nothing
leave_temp = nothing
in_furnace = nothing

"Process to start ingots arriving at the furnace, for ever."
@process scheduler() begin
    dist = Exponential(MEAN_INTERARRIVAL_TIME)
    for i in Iterators.countfrom(0)
        @schedule now ingot(i)
        work(rand(dist))
    end
end

"The ith ingot, which waits for a pit and heats there."
@process ingot(i::Integer) begin
    initial_temp = rand(Uniform(100.0, 200.0))
    heat_coeff = 0.07 + rand(Normal(0.05, 0.01))
    final_temp = rand(Uniform(800.0, 1000.0))
    temp = Variable(initial_temp; continuous = true)
    arrived = current_time()
    @with_resource pits begin
        wait_time[] = current_time() - arrived
        start = current_time()
        in_furnace[] += 1
        @work_continuously until temp[] >= final_temp begin
            temp.dt = (FURNACE_TEMP - temp[]) * heat_coeff
        end
        in_furnace[] -= 1
        heat_time[] = current_time() - start
        leave_temp[] = temp[]
    end
    total_ingots[] += 1
end

"Print the report and stop the simulation."
@event end_of_run() begin
    println("--- Report after $(current_time()) simulated hours - ",
            "$(total_ingots[]) ingots processed ---")
    print_stats(wait_time, title="Ingot Waiting Time Statistics")
    print_stats(heat_time, title="Ingot Heating Time Statistics")
    print_stats(leave_temp, title="Final Temperature Statistics")
    plot_history(leave_temp, title="Final Temperature Histogram")
    print_stats(in_furnace, title="Furnace Utilization Statistics")
    plot_history(in_furnace, title="Furnace Utilization History")
    stop_simulation()
end

"Run the simulation."
function run_simulation()
    Random.seed!(SEED)
    println("EventLoom.jl Continuous Simulation Example")
    println("Ingot Furnace Model 2b, with Steps of at Most a Minute, with $N_PITS Pits")
    println("  Inter-arrival time = Exponential($MEAN_INTERARRIVAL_TIME)")
    println("  Initial temperature = Uniform(100.0, 200.0)")
    println("  Heat coefficient = 0.07 + Normal(0.05, 0.01)")
    println("  Final temperature = Uniform(800.0, 1000.0)")
    println("  Furnace temperature = $FURNACE_TEMP")
    println("  Longest integration step = 1/60 hours")
    @simulation begin
        integration!(max_step = MAX_STEP)
        global pits = Resource(N_PITS, "pits")
        global total_ingots = Variable(0; data = :none)
        global wait_time = Variable{Float64}(; data = :tally)
        global heat_time = Variable{Float64}(; data = :tally)
        global leave_temp = Variable{Float64}(; data = :tally, history = true)
        global in_furnace = Variable{Int}(; history = true)
        @schedule at 0.0 scheduler()
        @schedule at END_TIME end_of_run()
        start_simulation()
    end
end

run_simulation()
