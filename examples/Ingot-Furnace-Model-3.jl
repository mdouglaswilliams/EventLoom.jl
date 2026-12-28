# # Ingot Furnace Model 3: A Furnace That Heats Up
#
# An EventLoom.jl example of **continuous simulation** in which **two kinds of
# process work continuously, and one's equation reads the other's variable**:
# ingots arrive at a furnace with seven soaking pits, and each one heats, by a
# differential equation, until it reaches its final temperature, while the
# furnace itself heats up.
#
# It is a port of `model-3.rkt` in the Racket Simulation Collection. Unlike the
# other furnace models (`Ingot-Furnace-Model.jl`, `-2a` and `-2b`), the
# furnace's temperature isn't constant: a `furnace` process starts it at 1000
# degrees and heats it towards 2500 for the whole run. Each ingot heats towards
# the furnace's temperature at that moment, so all the temperatures are
# integrated together, as one system. As in `model-3.rkt`, steps are adaptive
# but never longer than a minute, and no ingot's temperature history is kept.
#
# With the same seed, the ingots don't arrive at the same times as in the other
# furnace models: the `furnace` process is one more task, and each task has its
# own random number generator, so the processes created after it draw other
# numbers.
#
# ## The model
#
# | Parameter | Value |
# |---|---|
# | Pits | `N_PITS = 7` |
# | Furnace temperature | From `INITIAL_FURNACE_TEMP = 1000.0` towards `FURNACE_LIMIT = 2500.0` degrees |
# | Furnace heating rate | `FURNACE_COEFF = 0.05` per hour |
# | Time between arrivals | Exponential, mean `MEAN_INTERARRIVAL_TIME = 1.5` hours |
# | Initial temperature | Uniform on [100, 200] |
# | Heat coefficient | 0.07 + Normal(0.05, 0.01), per hour |
# | Final temperature | Uniform on [800, 1000] |
# | Length of the run | `END_TIME = 720.0` hours |
# | Random seed | `SEED = 42`, so every run gives the same results |
# | Longest integration step | `MAX_STEP = 1/60` hours, adaptive |
#
# The furnace heats at a rate proportional to how much cooler it is than
# `FURNACE_LIMIT`, and an ingot in a pit at a rate proportional to how much
# cooler it is than the furnace, `F`:
#
#     dF/dt = (FURNACE_LIMIT - F) * FURNACE_COEFF
#     dT/dt = (F - T) * heat_coeff
#
# The furnace reaches about 2400 degrees in 54 hours, so most ingots heat
# faster than in the other furnace models, which keep it at 1500.
#
# ## The processes
#
# 1. **`furnace()`** makes the furnace's temperature, `furnace_temp`, a
#    continuous variable, and works continuously for ever, heating it.
# 2. **`scheduler()`** starts ingots for ever, with an exponential time between
#    them.
# 3. **`ingot(i)`** takes a pit with `@with_resource pits`, waiting in the queue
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
# include("examples/Ingot-Furnace-Model-3.jl")
# ```

using EventLoom
using Plots         # enables EventLoom's plot_history

using Distributions: Exponential, Normal, Uniform
using Random

EventLoom.greet()

const N_PITS = 7
const INITIAL_FURNACE_TEMP = 1000.0
const FURNACE_LIMIT = 2500.0   # the furnace heats towards this
const FURNACE_COEFF = 0.05
const END_TIME = 720.0         # hours
const MEAN_INTERARRIVAL_TIME = 1.5
const SEED = 42                # same results every run; change it for others
const MAX_STEP = 1 / 60        # hours: no step is longer than a minute

pits = nothing
furnace_temp = nothing
total_ingots = nothing
wait_time = nothing
heat_time = nothing
leave_temp = nothing
in_furnace = nothing

"The furnace, which heats for ever."
@process furnace() begin
    # A continuous variable belongs to the process that makes it
    global furnace_temp = Variable(INITIAL_FURNACE_TEMP; continuous = true)
    @work_continuously begin
        furnace_temp.dt = (FURNACE_LIMIT - furnace_temp[]) * FURNACE_COEFF
    end
end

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
            temp.dt = (furnace_temp[] - temp[]) * heat_coeff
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
    println("Ingot Furnace Model 3, with a Furnace That Heats Up, with $N_PITS Pits")
    println("  Inter-arrival time = Exponential($MEAN_INTERARRIVAL_TIME)")
    println("  Initial temperature = Uniform(100.0, 200.0)")
    println("  Heat coefficient = 0.07 + Normal(0.05, 0.01)")
    println("  Final temperature = Uniform(800.0, 1000.0)")
    println("  Furnace temperature from $INITIAL_FURNACE_TEMP towards $FURNACE_LIMIT, ",
            "at rate $FURNACE_COEFF")
    println("  Longest integration step = 1/60 hours")
    @simulation begin
        integration!(max_step = MAX_STEP)
        global pits = Resource(N_PITS, "pits")
        global total_ingots = Variable(0; data = :none)
        global wait_time = Variable{Float64}(; data = :tally)
        global heat_time = Variable{Float64}(; data = :tally)
        global leave_temp = Variable{Float64}(; data = :tally, history = true)
        global in_furnace = Variable{Int}(; history = true)
        @schedule now furnace()        # before the first ingot
        @schedule at 0.0 scheduler()
        @schedule at END_TIME end_of_run()
        start_simulation()
    end
end

run_simulation()
