# # Interacting Particles
#
# An EventLoom.jl example of **continuous simulation with live graphics**:
# particles attract each other and move in a plane, and a window draws their
# paths as the simulation runs. Each particle is a process, its position and
# velocity are continuous variables, and every particle's equations read the
# positions of all the others, so they are integrated together as one system.
#
# It is a port of `interactions.rkt` in the Racket Simulation Collection.
#
# ## The model
#
# | Parameter | Value |
# |---|---|
# | Particles | 20 to 39, chosen at random for each run, as in Racket; in the window, 20 to 40 at first, and the slider changes the range |
# | Lifetime of a particle | Uniform on [0, `P_LIFE`], `P_LIFE = 5000.0` |
# | Initial position | Uniform on [-1000, 1000] in x and in y |
# | Initial velocity | Uniform on [-1, 1] in x and in y |
# | Force constant | `F = 100.0` |
# | Integration | Fixed steps of 1.0 |
#
# Each particle is pulled towards each other living particle, in x and in y
# separately, by `F / r²`, where `r` is the distance between them, but never
# less than 10. A particle's acceleration is the sum of those pulls:
#
#     dvx/dt = Σ sign(xj - xi) F / max(100, r²)    dx/dt = vx
#     dvy/dt = Σ sign(yj - yi) F / max(100, r²)    dy/dt = vy
#
# When a particle's lifetime is over, it stops, and the others no longer feel
# it. The run ends when the last particle has died.
#
# ## The graphics
#
# A **monitor** (see `monitor!`) is called after each integration step, and
# after each particle starts or dies. It adds each living particle's position
# to its path, and about 30 times a second it updates the window and lets
# GLMakie draw it. It also keeps the run to `SPEED = 250.0` units of simulated
# time a second, so that a run lasts about 20 seconds and can be watched; the
# simulation itself takes about a second. The window shows:
#
# - at the top, a **slider** for the fewest and the most particles in a run,
#   from 20 to 200, starting at 20 and 40;
# - each particle's path, in its own color, with a dot where it is now;
# - a bar that fills as the particles die;
# - a **Seed** box and a **Run** button, which starts a run with that random
#   seed. The box starts at `SEED = 42`, so Run repeats the same particles
#   until you type another seed.
#
# Closing the window stops the run.
#
# ## Running it
#
# The example needs GLMakie (tested with GLMakie 0.13), which needs OpenGL 3.3
# and a display. From the repository's root folder, in the package REPL (type
# `]`):
#
# ```
# pkg> activate --temp
# pkg> dev .
# pkg> add GLMakie
# ```
#
# Then, at the Julia prompt:
#
# ```julia
# include("examples/Interacting-Particles.jl")
# ```
#
# and click **Run**. Run as a script, `julia examples/Interacting-Particles.jl`,
# it keeps the window open until you close it. While a run is going, it is the
# current simulation, so another `@simulation` at the prompt has to wait until
# it ends.
#
# Where the environment variable `CI` is `true`, as in continuous integration,
# there is no window: it runs one simulation, with a fixed seed, and prints a
# summary, without GLMakie.

using EventLoom
using Random

const HEADLESS = get(ENV, "CI", "") == "true"
if !HEADLESS
    using GLMakie
end

const F = 100.0                    # force constant
const P_LIFE = 5000.0              # longest lifetime of a particle
const N_MIN, N_MAX = 20, 40        # particles: N_MIN to N_MAX - 1
const X_MIN, X_MAX = -1000.0, 1000.0
const Y_MIN, Y_MAX = -1000.0, 1000.0
const V_MIN, V_MAX = -1.0, 1.0
const STEP = 1.0                   # fixed integration step
const SEED = 42                    # the same particles every run; the window's Seed box changes it
const SPEED = 250.0                # simulated time a second, in the window

uniform(a, b) = a + (b - a) * rand()

# The particles of the current run: whether each is alive, and its continuous
# variables, set when it starts
const N = Ref(0)
const ALIVE = Bool[]
const X = Union{Nothing, Variable{Float64}}[]
const Y = Union{Nothing, Variable{Float64}}[]
const VX = Union{Nothing, Variable{Float64}}[]
const VY = Union{Nothing, Variable{Float64}}[]
const DEAD = Ref(0)                # how many have died

"The ith particle, which moves until the end of its lifetime."
@process particle(i::Int) begin
    death_time = current_time() + uniform(0.0, P_LIFE)
    VX[i] = Variable(uniform(V_MIN, V_MAX); continuous = true, stats = false)
    VY[i] = Variable(uniform(V_MIN, V_MAX); continuous = true, stats = false)
    X[i] = Variable(uniform(X_MIN, X_MAX); continuous = true, stats = false)
    Y[i] = Variable(uniform(Y_MIN, Y_MAX); continuous = true, stats = false)
    ALIVE[i] = true                # the others feel it now
    @work_continuously until current_time() >= death_time begin
        xi, yi = X[i][], Y[i][]
        ax, ay = 0.0, 0.0
        for j in 1:N[]
            (j == i || !ALIVE[j]) && continue
            dx, dy = X[j][] - xi, Y[j][] - yi
            r2 = max(100.0, dx^2 + dy^2)
            ax += sign(dx) * F / r2
            ay += sign(dy) * F / r2
        end
        VX[i].dt = ax              # accelerations
        VY[i].dt = ay
        X[i].dt = VX[i][]          # velocities
        Y[i].dt = VY[i][]
    end
    ALIVE[i] = false               # the others no longer feel it
    DEAD[] += 1
end

"""
Run a simulation of `n` particles, with `monitor` as the simulation's monitor if
it isn't `nothing`. Return the time the run ended.
"""
function run_simulation(n::Int; monitor = nothing)
    N[] = n
    for v in (ALIVE, X, Y, VX, VY)
        empty!(v)
    end
    append!(ALIVE, fill(false, n))
    for v in (X, Y, VX, VY)
        append!(v, fill(nothing, n))
    end
    DEAD[] = 0
    @simulation begin
        integration!(step = STEP)
        isnothing(monitor) || monitor!(monitor)
        for i in 1:n
            @schedule at 0.0 particle(i)
        end
        start_simulation()
        current_time()
    end
end

"""
The number of particles for a run, from `lo` to `hi`: by default 20 to 39, as in
Racket.
"""
particles(lo = N_MIN, hi = N_MAX - 1) = rand(lo:hi)

const SLIDER_MIN, SLIDER_MAX = 20, 200   # the range of the window's slider

# The window

"""
Make the window and show it. Return the figure, the screen, and a function that
starts a run, as the Run button does.
"""
function show_window()
    fig = Figure(size = (800, 740))
    # At the top: the fewest and the most particles in a run
    counts = GridLayout(fig[1, 1]; tellwidth = false)
    Label(counts[1, 1], "Particles")
    slider = IntervalSlider(counts[1, 2]; range = SLIDER_MIN:SLIDER_MAX,
                            startvalues = (N_MIN, N_MAX), width = 400)
    Label(counts[1, 3], lift(((lo, hi),) -> "$lo to $hi", slider.interval);
          width = 80, halign = :left)
    ax = Axis(fig[2, 1]; title = "Interacting Particles", aspect = DataAspect(),
              limits = (X_MIN, X_MAX, Y_MIN, Y_MAX))
    hidedecorations!(ax)
    # The progress bar: the fraction of the particles that have died
    bar_ax = Axis(fig[3, 1]; height = 20, limits = (0, 1, 0, 1))
    hidedecorations!(bar_ax)
    done = Observable(0.0)
    poly!(bar_ax, lift(d -> Rect2f(0, 0, d, 1), done); color = :steelblue)
    status = Label(fig[4, 1], "Click Run to start"; tellwidth = false)
    controls = GridLayout(fig[5, 1]; tellwidth = false)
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
        Random.seed!(seed)
        n = particles(slider.interval[]...)
        empty!(ax)
        done[] = 0.0
        status.text[] = "Running with $n particles, seed $seed"
        # Each particle's path so far, and where it is now
        paths = [Point2f[] for _ in 1:n]
        path_obs = [Observable(path) for path in paths]
        here = Observable(fill(Point2f(NaN, NaN), n))
        colors = [RGBf(rand(), rand(), rand()) for _ in 1:n]
        for i in 1:n
            lines!(ax, path_obs[i]; color = colors[i], linewidth = 1)
        end
        scatter!(ax, here; color = colors, markersize = 6)
        function draw!()
            for i in 1:n
                notify(path_obs[i])
                here[][i] = ALIVE[i] ? paths[i][end] : Point2f(NaN, NaN)
            end
            notify(here)
            done[] = DEAD[] / n
            return nothing
        end
        started = time()
        last_drawn = Ref(started)
        function monitor()
            isopen(screen) || stop_simulation()     # the window was closed
            for i in 1:n
                ALIVE[i] && push!(paths[i], Point2f(X[i][], Y[i][]))
            end
            # Ahead of SPEED, wait; and draw about 30 times a second, letting
            # GLMakie draw the window
            ahead = current_time() / SPEED - (time() - started)
            if ahead > 1 / 30 || time() - last_drawn[] > 1 / 30
                draw!()
                sleep(max(ahead, 0.001))
                last_drawn[] = time()
            end
            return nothing
        end
        @async try
            t = run_simulation(n; monitor)
            isopen(screen) || return nothing    # closed: nothing to show
            draw!()
            when = round(t, digits = 1)
            status.text[] = DEAD[] == n ?
                "$n particles, seed $seed: the last died at time $when" :
                "$n particles, seed $seed: stopped at time $when"
        catch e
            showerror(stderr, e, catch_backtrace())
        finally
            running[] = false
        end
        return nothing
    end

    on(_ -> run!(), button.clicks)
    return fig, screen, run!
end

if HEADLESS
    Random.seed!(SEED)
    calls = Ref(0)
    n = particles()
    t = run_simulation(n; monitor = () -> calls[] += 1)
    println("Interacting Particles: $n particles, the last died at time ",
            round(t, digits = 1), ", after $(calls[]) monitor calls")
else
    fig, screen, run! = show_window()
    # As a script, until the window is closed; a Pluto notebook isn't interactive either
    isinteractive() || isdefined(Main, :PlutoRunner) || wait(screen)
end
