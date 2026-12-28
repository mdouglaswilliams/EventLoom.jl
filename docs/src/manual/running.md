# Running a simulation

## Simulations

[`@simulation`](@ref) runs its body in a new [`Simulation`](@ref), with the
clock at 0 and nothing scheduled, and returns the body's value. Everything a
model does, from scheduling to reading [`current_time`](@ref), happens inside
one:

```@example running
using EventLoom

@event hello() begin
    println(current_time(), ": hello")
end

result = @simulation begin
    @schedule at 2.0 hello()
    start_simulation()
    current_time()
end
nothing # hide
```

The body's value, here the time the run ended, is returned:

```@example running
result
```

Simulations can be nested, and each has its own clock. If the body throws, the
error is rethrown as a `TaskFailedException` that wraps it.

[`start_simulation`](@ref) runs everything scheduled, in time order, until
nothing is left or the simulation is stopped. In a [continuous
model](continuous.md#Working-continuously), a process working continuously
until a condition, or an activity waiting for its `@when` condition, keeps the
run going while the variables are integrated. It can be called again in the
same simulation, after scheduling more, to carry on from where the clock is. It
can't be called from an event or process of the simulation it is running.

When nothing is left to run, some processes may still be waiting.
[`waiting_processes`](@ref) lists them (see
[Processes that are stuck](processes.md#Processes-that-are-stuck)).

An error in an event or a process stops the run and is rethrown; an error in
a process comes as a [`EventLoom.ProcessError`](@ref EventLoom.ProcessError) that names
the process (see [Errors in a process](processes.md#Errors-in-a-process)).
Calling `current_time` and the like outside a simulation throws an error that
says so.

## Stopping a simulation

[`stop_simulation`](@ref)`(status)` stops the simulation at once, from an event
or a process. The rest of that event or process doesn't run, and neither does
anything still scheduled. `start_simulation` returns the status, which is
`nothing` if you give none or if the run ends on its own:

```@example running
@event clock(i) begin
    println(current_time(), ": tick ", i)
    @schedule in 1.0 clock(i + 1)
end

@event deadline() begin
    println(current_time(), ": out of time")
    stop_simulation(false)
end

status = @simulation begin
    @schedule at 0.0 clock(1)
    @schedule at 2.5 deadline()
    start_simulation()
end
nothing # hide
```

```@example running
status
```

[`EventLoom.succeed`](@ref) and [`EventLoom.fail`](@ref) are short for
`stop_simulation(true)` and `stop_simulation(false)`. A process that stops the
simulation ends there.

## Running until a given time

A model that runs forever, like the `clock` above, needs something to stop it.
To end the run at a given time, pass `until` to [`start_simulation`](@ref):

```@example running
@simulation begin
    @schedule at 0.0 clock(1)
    start_simulation(until = 1.5)
    println("stopped at ", current_time())
    start_simulation(until = 3.0)
    println("stopped at ", current_time())
end
```

Everything due up to and including `until` runs, and the clock is then set to
`until`, even if the last event was earlier, so time-weighted statistics cover
the whole period. Later events stay scheduled, and the next call carries on
with them.

## Warming up

A model usually starts empty, so its first results aren't typical of how it
runs later. To leave them out, run the model for a while, start the statistics
again with [`reset_stats!`](@ref), and carry on:

```@example running
@process client(tellers) begin
    @with_resource tellers begin
        work(3.0)
    end
end

@event clients(tellers) begin
    @schedule now client(tellers)
    @schedule in 2.0 clients(tellers)
end

tellers = Resource(2, "tellers")
@simulation begin
    @schedule at 0.0 clients(tellers)
    start_simulation(until = 100.0)       # warm up
    reset_stats!(tellers)
    start_simulation(until = 1100.0)      # measure for 1000 time units
end
print_stats(tellers.allocated; title = "Tellers busy")
```

Reset each variable, resource and queue you measure. Their values, the units in
use and the processes waiting stay as they are. A process waiting at the reset
records its full wait, including the part before it, when it gets a unit.

## Tracing

Turn on tracing with [`current_trace!`](@ref) to print every event as it runs
and every change in a process's state, with the time:

```@example running
@process worker() begin
    work(1.5)
end

@simulation begin
    current_trace!(true)
    @schedule at 0.0 worker()
    @schedule at 1.0 hello()
    start_simulation()
end
```

Tracing can produce a lot of output, so it's off by default.

## Monitoring a run

A monitor is a function that EventLoom calls as the run goes on, to watch it:
to draw the model, show progress, or check on it. Set one with
[`monitor!`](@ref). It is called after each event, activity start or stop, or
stretch of a process that runs, and, in a [continuous
model](continuous.md), after each integration step:

```@example running
@simulation begin
    monitor!(() -> println("  monitor at ", current_time()))
    @schedule at 0.0 worker()
    @schedule at 1.0 hello()
    start_simulation()
end
```

The monitor belongs to the simulation, and can be set or changed from the model
before the run, or from any event or process during it; `monitor!(nothing)`
removes it. It is also called when the clock moves to the `until` time of
[`start_simulation`](@ref). It should only look at the model, not change it. If
it calls [`stop_simulation`](@ref), the run stops, as a window being closed
might require, and an error in it stops the run with that error. With no
monitor, the run doesn't slow down.

[Interacting-Particles.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Interacting-Particles.jl)
uses a monitor to draw particles in a GLMakie window as they move.

### Live graphics

A run usually goes far faster than anyone could watch, and while it runs,
nothing else in Julia does, including the window's drawing. The two GLMakie
examples,
[Interacting-Particles.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Interacting-Particles.jl)
and
[Ingot-Furnace-Model-3-Graphical.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Ingot-Furnace-Model-3-Graphical.jl),
deal with this in the same way:

- **Run in the background.** A Run button starts the simulation with `@async`,
  so the window stays responsive. A flag ignores the button while a run is going,
  so that only one run draws into the window at a time.
- **Pace the run.** The monitor compares the simulated time with the time since
  the run began, at a chosen number of simulated units a second, and when the
  run is ahead, it updates the plots and calls `sleep`. Sleeping both slows the
  run down and lets GLMakie draw the window. It also draws about 30 times a
  second when the run is behind, so the window keeps up.
- **Stop when the window closes.** The monitor calls
  [`stop_simulation`](@ref) once `isopen(screen)` is false.
- **Keep the monitor cheap.** It is called after every event and integration
  step, so it should only copy values into the plots' observables, and draw no
  more often than needed.

```julia
started = time()
monitor!() do
    isopen(screen) || stop_simulation()
    ahead = current_time() / SPEED - (time() - started)
    if ahead > 1 / 30
        update_plots!()
        sleep(ahead)
    end
end
```

Run as a script, an example waits with `wait(screen)` until the window is
closed. With the environment variable `CI` set to `true`, both run without a
window, as they do in continuous integration.

## Repeatable runs

EventLoom uses no random numbers itself, so a model gives the same results
every run if it seeds the random number generator first, with
`Random.seed!(n)`. Another version of Julia may give other random numbers from
the same seed, and so other results. Each process runs as a Julia task, and each
task has its own random number generator, seeded when the task is created. So
adding a process to a model, even one that draws no random numbers, can change
the numbers that the processes created after it draw. Things scheduled for the
same time always run in the same order (see
[Scheduling](events.md#Scheduling)).

## Many runs

One run of a model with random times gives one answer, which depends on those
times. A Monte Carlo simulation does many runs, each with its own random
numbers, and gathers statistics over them.

[`seed`](@ref) makes a seed from several numbers, such as the number of the run
and of the process. With a random number generator for each process, every run
is different but repeatable, and the random numbers one process draws don't
depend on what the others do.

This bank has two tellers and 100 customers. Each run gives one value, the
average wait, to a tallied [`Var`](@ref Variable):

```@example running
using Random

@process customer(run, i, tellers) begin
    rng = MersenneTwister(seed(run, 2, i))         # 2 for customers
    @with_resource tellers begin
        work(2.0 + 8.0 * rand(rng))                # uniform on [2, 10)
    end
end

@process arrivals(run, n, tellers) begin
    rng = MersenneTwister(seed(run, 1))            # 1 for arrivals
    for i in 1:n
        @schedule now customer(run, i, tellers)
        i < n && work(-4.0 * log(rand(rng)))       # exponential, mean 4
    end
end

function average_wait(run)
    tellers = Resource(2, "tellers"; history = false)
    @simulation begin
        @schedule at 0.0 arrivals(run, 100, tellers)
        start_simulation()
    end
    return tellers.wait.stats.mean
end

waits = Var{Float64}(data = :tally)
for run in 1:1000
    waits[] = average_wait(run)
end
print_stats(waits; title = "Average wait over 1000 runs")
```

The averages vary a lot from run to run, so a single run could mislead you. The
mean over many runs is more certain. This gives an approximate 95% confidence
interval for it:

```@example running
s = waits.stats
margin = 1.96 * s.stddev / sqrt(s.n - 1)
println(round(s.mean; digits = 2), " ± ", round(margin; digits = 2))
```

It divides by `n - 1` because `stddev` is that of the values themselves, not an
estimate from a sample. The runs are independent, which the formula needs. The
waits within one run aren't, so don't use it on those.

The
[open-loop and closed-loop bank examples](../examples.md) do 10,000 runs each.

Do the runs one after another, as here. Simulations can't run at the same time in
different tasks, for example with `@async`, `Threads.@spawn` or
`Threads.@threads`, because the current simulation is shared by the whole Julia
session. Starting one while another task's is running throws an error. To use
several cores, run separate Julia processes, for example with the `Distributed`
standard library.

## Long runs

To save time and memory in long runs:

- Create resources with `history = false` if you don't need to plot them (see
  [Resource statistics](resources.md#Statistics)). Do the same for
  `ActivityStats` and `ProcessStats`. Variables keep no history unless you ask for
  one.
- Leave tracing off.
- In a [continuous model](continuous.md), create continuous variables with
  `stats = false` if you don't need their statistics: each one is recorded after
  every integration step. A short `max_step` or `step` makes many more steps, and
  so a slower run; use the longest that gives the accuracy you need.
- Keep a [monitor](#Monitoring-a-run) cheap, or leave it off, since it is called
  after every event and integration step.

A run slows down as more events and processes are scheduled at once, and
processes slow down more than events. In the repository's benchmark, going from 10
to 100,000 of them makes an event take about 4 times as long, and a step of a
process about 25 times.
