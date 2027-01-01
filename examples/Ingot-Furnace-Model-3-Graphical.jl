# # Ingot Furnace Model 3, Graphical
#
# An EventLoom.jl example of **continuous simulation in a window**: the furnace
# model 3 (`Ingot-Furnace-Model-3.jl`), in which the furnace heats up while the
# ingots in its pits heat towards it, run from a GLMakie window with a progress
# bar, its report and its plots.
#
# It is a port of `model-3-graphical.rkt` in the Racket Simulation Collection.
# There, the report and its plots are written into a text area in the window.
# Here, the window has:
#
# - the **report**, the statistics as text, when the run ends;
# - the **temperature of every 100th ingot**, against the hours since it
#   arrived, drawn as each one leaves the furnace: flat while it waits for a
#   pit, then rising;
# - the **final temperature histogram**, updated as each ingot leaves, with its
#   range recomputed each time;
# - the **furnace utilization history**, also updated as each ingot leaves,
#   over the whole run, from 0 to `END_TIME` hours;
# - at the bottom, a **progress bar** for simulated time, from 0 to `END_TIME`,
#   which a monitor (see `monitor!`) moves forward, a status line, and in the
#   last row a **Seed** box and a **Run** button, which starts a run with that
#   random seed.
#
# The simulation takes about a second, so the monitor keeps it to
# `SPEED = 72.0` simulated hours a second, and a run lasts about 10 seconds.
#
# ## The model
#
# The same as in `Ingot-Furnace-Model-3.jl`:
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
# | Random seed | `SEED = 42` at first, so every run gives the same results; the window's Seed box changes it |
# | Longest integration step | `MAX_STEP = 1/60` hours, adaptive |
#
#     dF/dt = (FURNACE_LIMIT - F) * FURNACE_COEFF     (the furnace)
#     dT/dt = (F - T) * heat_coeff                     (an ingot in a pit)
#
# As in `model-3-graphical.rkt`, every 100th ingot keeps its temperature
# history. Only the random draws differ from model 3, because the window's run
# is started from its own task; see "Repeatable runs" in the manual.
#
# ## Running it
#
# The example needs Distributions and GLMakie (tested with GLMakie 0.13), which
# needs OpenGL 3.3 and a display. From the repository's root folder, in the
# package REPL (type `]`):
#
# ```
# pkg> activate --temp
# pkg> dev .
# pkg> add Distributions GLMakie
# ```
#
# Then, at the Julia prompt:
#
# ```julia
# include("examples/Ingot-Furnace-Model-3-Graphical.jl")
# ```
#
# and click **Run**. Run as a script, it keeps the window open until you close
# it. Closing the window stops a run.
#
# Where the environment variable `CI` is `true`, as in continuous integration,
# there is no window: it runs the model once and prints the report, without
# GLMakie.

using EventLoom
using Distributions: Exponential, Normal, Uniform
using Printf
using Random

const HEADLESS = get(ENV, "CI", "") == "true"
if !HEADLESS
    using GLMakie
end

const N_PITS = 7
const INITIAL_FURNACE_TEMP = 1000.0
const FURNACE_LIMIT = 2500.0   # the furnace heats towards this
const FURNACE_COEFF = 0.05
const END_TIME = 720.0         # hours
const MEAN_INTERARRIVAL_TIME = 1.5
const SEED = 42                # same results every run; the window's Seed box changes it
const MAX_STEP = 1 / 60        # hours: no step is longer than a minute
const SPEED = 72.0             # simulated hours a second, in the window

pits = nothing
furnace_temp = nothing
total_ingots = nothing
wait_time = nothing
heat_time = nothing
leave_temp = nothing
in_furnace = nothing

# Called with (i, arrived, temp) when each ingot leaves, if it isn't nothing
const ON_LEAVE = Ref{Any}(nothing)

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
    # A variable's history is chosen when it is made: keep every 100th ingot's
    temp = Variable(initial_temp; continuous = true, history = i % 100 == 0)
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
    isnothing(ON_LEAVE[]) || ON_LEAVE[](i, arrived, temp)
end

"Stop the simulation at the end of the run."
@event end_of_run() begin
    stop_simulation()
end

"Write the statistics of `var` to `io`, as `print_stats` does."
function write_stats(io::IO, var::Variable, title::AbstractString)
    s = var.stats
    println(io, title)
    for (name, value) in (("min", s.min), ("max", s.max), ("n", s.n),
                          ("mean", s.mean), ("variance", s.variance),
                          ("stddev", s.stddev))
        @printf(io, "%8s = %.6g\n", name, value)
    end
    println(io)
    return nothing
end

"Write the report to `io`."
function report(io::IO)
    println(io, "Report after $(current_time()) simulated hours")
    println(io, "$(total_ingots[]) ingots processed\n")
    write_stats(io, wait_time, "Ingot Waiting Time Statistics")
    write_stats(io, heat_time, "Ingot Heating Time Statistics")
    write_stats(io, leave_temp, "Final Temperature Statistics")
    write_stats(io, in_furnace, "Furnace Utilization Statistics")
    @printf(io, "Furnace temperature at the end = %.1f\n", furnace_temp[])
    return nothing
end

"""
Run the simulation, with `monitor` as its monitor if it isn't `nothing`, and
`finish()` called at the end of the run, inside the simulation.
"""
function run_simulation(; monitor = nothing, finish = () -> report(stdout))
    @simulation begin
        integration!(max_step = MAX_STEP)
        isnothing(monitor) || monitor!(monitor)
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
        finish()
    end
end

# The window

"""
Make the window and show it. Return the figure, the screen, and a function that
starts a run, as the Run button does.
"""
function show_window()
    fig = Figure(size = (1100, 750))
    text = Label(fig[1, 1], ""; font = "DejaVu Sans Mono", fontsize = 13,
                 justification = :left, halign = :left, valign = :top,
                 width = 380, tellheight = false)
    plots = fig[1, 2] = GridLayout()
    ingots_ax = Axis(plots[1, 1]; title = "Ingot Temperature Histories",
                     xlabel = "Hours since arrival", ylabel = "Degrees")
    hist_ax = Axis(plots[2, 1]; title = "Final Temperature Histogram",
                   xlabel = "Degrees", ylabel = "Ingots")
    util_ax = Axis(plots[3, 1]; title = "Furnace Utilization History",
                   xlabel = "Hours", ylabel = "Ingots in the furnace")
    # At the bottom, as in Interacting-Particles.jl: the progress bar for
    # simulated time, the status line, and the Seed box and Run button
    bar_ax = Axis(fig[2, 1:2]; height = 20, limits = (0, END_TIME, 0, 1))
    hidedecorations!(bar_ax)
    progress = Observable(0.0)
    poly!(bar_ax, lift(t -> Rect2f(0, 0, t, 1), progress); color = :steelblue)
    status = Label(fig[3, 1:2], "Click Run to start"; tellwidth = false)
    controls = GridLayout(fig[4, 1:2]; tellwidth = false)
    Label(controls[1, 1], "Seed")
    seed_box = Textbox(controls[1, 2]; stored_string = string(SEED),
                       validator = Int, width = 100)
    button = Button(controls[1, 3]; label = "Run")
    screen = display(fig)
    running = Ref(false)

    function run!()
        running[] && return nothing     # one run at a time
        # The seed as typed, even if Enter wasn't pressed
        seed = tryparse(Int, strip(seed_box.displayed_string[]))
        if isnothing(seed)
            status.text[] = "The seed must be a whole number"
            return nothing
        end
        seed_box.displayed_string[] = string(seed)
        seed_box.stored_string[] = string(seed)   # shown as accepted, not pending
        running[] = true
        for ax in (ingots_ax, hist_ax, util_ax)
            empty!(ax)
        end
        text.text[] = ""
        progress[] = 0.0
        status.text[] = "Running with seed $seed"
        Random.seed!(seed)
        # The final temperatures so far, and the utilization history so far
        temps = Observable(Float64[])
        util = Observable(Point2f[])
        stairs!(util_ax, util; step = :post, color = :steelblue)
        limits!(util_ax, 0, END_TIME, -0.25, N_PITS + 0.5)
        update_util!() = (h = history_data(in_furnace); util[] = Point2f.(h.times, h.values))
        ON_LEAVE[] = function (i, arrived, temp)
            push!(temps[], temp[])
            if length(temps[]) == 2           # a histogram needs a range
                hist!(hist_ax, temps; bins = 20, color = :steelblue,
                      strokecolor = :white, strokewidth = 1)
            end
            length(temps[]) >= 2 && (notify(temps); autolimits!(hist_ax))
            update_util!()
            if !isnothing(temp.history)       # every 100th ingot
                h = history_data(temp)        # times count from its arrival
                stairs!(ingots_ax, h.times, h.values; step = :post, label = "Ingot $i")
                autolimits!(ingots_ax)
            end
            return nothing
        end
        started = time()
        last_drawn = Ref(started)
        function monitor()
            isopen(screen) || stop_simulation()     # the window was closed
            # Ahead of SPEED, wait; and draw about 30 times a second
            ahead = current_time() / SPEED - (time() - started)
            if ahead > 1 / 30 || time() - last_drawn[] > 1 / 30
                progress[] = current_time()
                sleep(max(ahead, 0.001))            # let GLMakie draw
                last_drawn[] = time()
            end
            return nothing
        end
        function finish()
            isopen(screen) || return nothing        # closed: nothing to show
            progress[] = current_time()
            io = IOBuffer()
            report(io)
            text.text[] = String(take!(io))
            update_util!()                    # to the end of the run
            isempty(ingots_ax.scene.plots) || axislegend(ingots_ax; position = :rb)
            status.text[] = "Done: $(total_ingots[]) ingots, with seed $seed"
            return nothing
        end
        @async try
            run_simulation(; monitor, finish)
        catch e
            showerror(stderr, e, catch_backtrace())
        finally
            ON_LEAVE[] = nothing
            running[] = false
        end
        return nothing
    end

    on(_ -> run!(), button.clicks)
    return fig, screen, run!
end

if HEADLESS
    Random.seed!(SEED)
    println("EventLoom.jl Continuous Simulation Example")
    println("Ingot Furnace Model 3, Graphical, with $N_PITS Pits (no window)\n")
    run_simulation()
else
    fig, screen, run! = show_window()
    # As a script, until the window is closed; a Pluto notebook isn't interactive either
    isinteractive() || isdefined(Main, :PlutoRunner) || wait(screen)
end
