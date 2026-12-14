# EventLoom.jl

*Events and processes woven together*

[![Docs](https://img.shields.io/badge/docs-dev-blue.svg)](https://mdouglaswilliams.github.io/EventLoom.jl/dev/)
[![CI](https://github.com/mdouglaswilliams/EventLoom.jl/actions/workflows/CI.yml/badge.svg)](https://github.com/mdouglaswilliams/EventLoom.jl/actions/workflows/CI.yml)
[![Coverage](https://codecov.io/gh/mdouglaswilliams/EventLoom.jl/branch/main/graph/badge.svg)](https://codecov.io/gh/mdouglaswilliams/EventLoom.jl)
[![Documentation](https://github.com/mdouglaswilliams/EventLoom.jl/actions/workflows/Documentation.yml/badge.svg)](https://github.com/mdouglaswilliams/EventLoom.jl/actions/workflows/Documentation.yml)
[![Julia 1.10+](https://img.shields.io/badge/julia-1.10%2B-9558B2.svg)](https://julialang.org/downloads/)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE.md)

EventLoom is a Julia package for discrete-event simulation. You build a model
from **events**, which happen at an instant, **activities**, which have a
start, a duration and a stop, and **processes**, which run over time and are
written as ordinary sequential code. You schedule them on a simulated clock, and **resources** and **variables** collect statistics such
as queue lengths and waiting times as the simulation runs.

EventLoom is in early development. The API may change, and the package isn't
in the Julia General registry yet.

The [documentation](https://mdouglaswilliams.github.io/EventLoom.jl/dev/) has a
full manual and an API reference. Its
[Background](https://mdouglaswilliams.github.io/EventLoom.jl/dev/background/)
page introduces modeling and simulation and the event-, activity- and
process-based approaches to discrete-event simulation. It works through a
small bank by hand, and then gets the same numbers with EventLoom. This README
is a shorter tour.

## Contents

- [Why Julia](#why-julia)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Scheduling](#scheduling)
- [Activities](#activities)
- [Processes](#processes)
- [Messages](#messages)
- [Resources](#resources)
- [Statistics](#statistics)
- [Plotting](#plotting)
- [Stopping a simulation](#stopping-a-simulation)
- [Many runs](#many-runs)
- [Tracing](#tracing)
- [API](#api)
- [Examples](#examples)
- [Development](#development)
- [Use of AI](#use-of-ai)

## Why Julia

Julia suits EventLoom because a discrete-event engine needs two things that
usually pull against each other: code that is easy to write and read, and a run
loop fast enough for millions of events. Julia gives both. Models read almost
like pseudocode, and the JIT compiler turns them into native code that runs
close to C speed, so you don't end up with a slow scripting front end over a
compiled core. Julia's tasks are lightweight coroutines that can switch
directly with `yieldto`, and they map onto the process-based approach, so each
customer, teller or machine can be written as an ordinary sequential function
that waits and resumes. Macros like `@process` and `@simulation` hide the
scheduling details. The rest of the ecosystem, including plotting, statistics,
random number generation and documentation, works with the engine without glue
code.

- **Speed without a second language:** The run loop, event list and resource
  queues are written in Julia and compiled to native code. You don't need to
  rewrite hot paths in C or C++, and type-stable code keeps dispatch overhead
  low.
- **Coroutines built in:** Julia's tasks let a process suspend in the middle of
  a function and resume later. That's what lets EventLoom offer process-based
  modeling without threads or callback chains.
- **Macros for a modeling language:** `@event`, `@process`, `@schedule` and
  `@simulation` give EventLoom a compact modeling syntax that still compiles to
  plain Julia, so errors and stack traces point at the user's own code.
- **Multiple dispatch:** Generic functions such as `request`, `release` and
  `plot_history` can be extended for new types without changing the engine.
- **Package extensions:** Plots support lives in a separate extension that
  loads only when Plots does, so the core package stays light.
- **Numerical and statistics libraries:** Distributions.jl and the `Random`
  standard library give models good random-variate generation right next to
  the model, as the examples show.
- **Reproducibility:** Seeded random number generators and Julia's package
  manager, with `Project.toml` and `Manifest.toml`, make it easy to rerun a
  model exactly.
- **Interactive work:** The REPL, Pluto and Jupyter let modelers build up a
  model step by step, look at its state and plot results in the same session.
- **Documentation and testing:** Documenter runs the examples in the manual
  when the docs are built, so they're checked against the current code every
  time.

## Installation

EventLoom needs Julia 1.10 or later. Install it from GitHub in the package
REPL, which you open by typing `]`:

```julia
pkg> add https://github.com/mdouglaswilliams/EventLoom.jl
```

The package was called SimEngine until December 2026. If you installed it
under that name, remove it first with `pkg> rm SimEngine`, and change
`using SimEngine` to `using EventLoom` in your models.

To check it, load it and print its banner, which shows the EventLoom and Julia
versions:

```julia
using EventLoom
greet()
```

## Quick start

An event is a function defined with `@event`. Calling it creates the event
without running it, and `@schedule` sets the time it runs:

```julia
using EventLoom

@event arrive(name) begin
    println(current_time(), ": ", name, " arrives")
end

@simulation begin
    @schedule at 1.0 arrive("Ann")
    @schedule in 2.5 arrive("Bob")
    start_simulation()
end
```

```
1.0: Ann arrives
2.5: Bob arrives
```

`@simulation` runs its body in a new simulation, with the clock at 0, and
returns the body's value. `start_simulation()` runs everything scheduled, in
time order, until nothing is left or the simulation is stopped.

## Scheduling

| | Runs the event or process |
|---|---|
| `@schedule at t f(...)` | at time `t` |
| `@schedule in dt f(...)` | `dt` time units from now |
| `@schedule now f(...)` | now, after everything already due now |
| `@schedule immediate f(...)` | now, before everything already due now |

Things scheduled for the same time run in the order they were scheduled.
Events can schedule other events, so a model can keep itself going:

```julia
@event tick(i) begin
    println(current_time(), ": tick ", i)
    i < 3 && @schedule in 1.0 tick(i + 1)
end

@simulation begin
    @schedule at 0.0 tick(1)
    start_simulation()
end
```

```
0.0: tick 1
1.0: tick 2
2.0: tick 3
```

## Activities

An activity is something that takes time. Define one with `@activity`, giving
its start, its duration and its stop:

```julia
@activity service(customer, idle) begin
    @start begin
        teller = pop!(idle)
        println(current_time(), ": ", teller, " starts serving ", customer)
    end
    @duration 3.0
    @stop begin
        println(current_time(), ": ", teller, " finishes serving ", customer)
        push!(idle, teller)
    end
end

@simulation begin
    idle = ["Tom", "Sue"]
    @schedule at 0.0 service("Ann", idle)
    @schedule at 1.0 service("Bob", idle)
    start_simulation()
end
```

```
0.0: Sue starts serving Ann
1.0: Tom starts serving Bob
3.0: Sue finishes serving Ann
4.0: Tom finishes serving Bob
```

The stop can use variables set in the start, such as `teller`. The duration can
be any expression, such as a random number, and is worked out when the activity
starts. `@start` and `@stop` can be left out.

To make an activity wait until a condition is true, add `@when` as its first
section. With `@when !isempty(idle)`, a service scheduled while both tellers are
busy starts when one of them is idle. The
[manual](https://mdouglaswilliams.github.io/EventLoom.jl/dev/manual/activities/#Waiting-for-a-condition)
explains when conditions are checked.

To record how long activities wait, how many are waiting and how many are in
progress, create an `ActivityStats` and name it in a `@stats` section, before the
others:

```julia
@activity service(customer, idle, line) begin
    @stats line
    @when !isempty(idle)
    @start teller = pop!(idle)
    @duration 3.0
    @stop push!(idle, teller)
end

line = ActivityStats("service")
@simulation begin
    idle = ["Tom", "Sue"]
    for customer in ("Ann", "Bob", "Cy")
        @schedule at 0.0 service(customer, idle, line)
    end
    start_simulation()
end

(line.wait.stats.mean, line.queue_length.stats.mean, line.active.stats.mean)
```

```
(1.0, 0.5, 1.5)
```

An activity can't wait for a resource or be interrupted. Use a process for
that.

## Processes

A process is a function defined with `@process`. Its body runs over simulated
time: `work(dt)` lets `dt` time units pass before the next line runs.
`hold(dt)` does the same, and reads better when the process is waiting rather
than working.

```julia
@process job(name, d) begin
    println(current_time(), ": ", name, " starts")
    work(d)
    println(current_time(), ": ", name, " finishes")
end

@simulation begin
    @schedule at 0.0 job("A", 3.0)
    @schedule at 1.0 job("B", 1.0)
    start_simulation()
end
```

```
0.0: A starts
1.0: B starts
2.0: B finishes
3.0: A finishes
```

To record how many processes are in the system and how long each one stays,
waiting included, create a `ProcessStats` and name it in `@stats`, as the first
line of the process:

```julia
@process visitor(tellers, visits) begin
    @stats visits
    @with_resource tellers begin
        work(5.0)
    end
end

tellers = Resource(1, "teller")
visits = ProcessStats("visitors")
@simulation begin
    @schedule at 0.0 visitor(tellers, visits)
    @schedule at 1.0 visitor(tellers, visits)
    start_simulation()
end

(visits.in_system.stats.mean, visits.time_in_system.stats.mean)
```

```
(1.4, 7.0)
```

You can also stop and restart a process from outside it:

- `notice = interrupt(p)` takes a working process `p` off the clock. It returns
  a notice whose `time` is the time `p` still had left to work. A process
  waiting for a resource is taken out of the queue instead, and one waiting to
  accept a message stops waiting.
- `resume(p, notice)` puts it back, to finish `notice.time` from now. You can
  change `notice.time` first, for example when the process speeds up.
- `cancel(p)` ends `p`, for example a customer who has to leave. It gives back
  the units it took with `@with_resource`.
- Inside a process, `suspend()` waits until something else schedules the
  process again, for example with `@schedule now p`.

```julia
@process long_job() begin
    work(10.0)
    println(current_time(), ": done")
end

@event pause(p) begin
    notice = interrupt(p)
    println(current_time(), ": paused with ", notice.time, " left")
    @schedule in 3.0 restart(p, notice)
end

@event restart(p, notice) begin
    println(current_time(), ": restarted")
    resume(p, notice)
end

@simulation begin
    p = long_job()
    @schedule at 0.0 p
    @schedule at 4.0 pause(p)
    start_simulation()
end
```

```
4.0: paused with 6.0 left
7.0: restarted
13.0: done
```

## Messages

Processes can send each other messages. `@send` waits until the other process
accepts the message and answers it, and `@accept` waits for a message to arrive.
The value of the `@accept` body is the answer:

```julia
@process clerk() begin
    while true
        @accept caller price(item, quantity) begin
            work(1.0)                     # takes 1 time unit to answer
            quantity * length(item)
        end
    end
end

@process buyer(item, quantity, seller) begin
    cost = @send seller price(item, quantity)
    println(current_time(), ": ", item, " costs ", cost)
end

@simulation begin
    seller = clerk()
    @schedule at 0.0 seller
    @schedule at 1.0 buyer("tea", 2, seller)
    @schedule at 1.5 buyer("coffee", 1, seller)
    start_simulation()
end
```

```
2.0: tea costs 6
3.0: coffee costs 6
```

`@select` accepts one message of several kinds, each with its own condition. The
[manual](https://mdouglaswilliams.github.io/EventLoom.jl/dev/manual/processes/#Messages-between-processes)
explains all three.

## Resources

A resource has a fixed number of units, such as tellers in a bank.
`@with_resource r begin ... end` waits for a unit of `r`, runs its body and then
releases the unit. Processes that are waiting are served in the order they
asked. `request(r)` and `release(r)` are the two halves, if you need them
separately.

To take several units at once, or to go ahead of others in the queue, add a
number of units or a priority. The highest priority is served first:

| | |
|---|---|
| `@with_resource r 2 begin ... end` | `request(r, 2)`, `release(r, 2)` |
| `@with_resource r priority=1 begin ... end` | `request(r; priority = 1)`, `release(r)` |
| `@with_resource r 2 priority=1 begin ... end` | `request(r, 2; priority = 1)`, `release(r, 2)` |

A process that needs several units isn't overtaken by later ones that need
fewer, and a higher priority doesn't take units from a process that has them.

To limit how long a process waits, add a patience, as in
`@with_resource r patience=5.0 begin ... end`. If it runs out, the process leaves
the queue, skips the body and carries on. `request(r; patience = 5.0)` returns
`false` then, and `true` if it got the unit.

Here is a bank with two tellers and 100 customers:

```julia
using Random
Random.seed!(42)

@process customer(i, tellers) begin
    @with_resource tellers begin
        work(2.0 + 8.0 * rand())          # service time: uniform on [2, 10)
    end
end

@process generator(n, tellers) begin
    for i in 1:n
        @schedule now customer(i, tellers)
        i < n && work(-4.0 * log(rand())) # time to next arrival: exponential, mean 4
    end
end

tellers = Resource(2, "tellers")
@simulation begin
    @schedule at 0.0 generator(100, tellers)
    start_simulation()
end

print_stats(tellers.wait; title = "Teller Queue Wait Time Statistics")
println("Mean queue length: ", tellers.queue_length.stats.mean)
```

```
Teller Queue Wait Time Statistics
     min = 0.0
     max = 13.682072874822325
       n = 100
    mean = 3.0810375622819244
variance = 12.19137692554862
  stddev = 3.491615231601074
Mean queue length: 0.7471876611819556
```

Each resource keeps statistics in five variables:

- `available`, `allocated` and `queue_length` are weighted by time;
- `wait` records one waiting time for each request. A process still queued
  when the run ends has the time it has waited so far recorded then. If you
  continue the run, its full wait replaces that;
- `abandoned` records one waiting time for each process that gave up. They aren't
  in `wait`.

All but `available` also keep a history for [plotting](#plotting), which grows
for as long as the simulation runs. For long runs, create the resource with
`Resource(2, "tellers"; history = false)` to keep the statistics only.

## Statistics

A `Var`, short for `Variable`, holds a value and keeps statistics on it as it
changes:

```julia
in_bank = Var(0)                      # weighted by time

@process visitor(d) begin
    increment!(in_bank, 1)
    work(d)
    decrement!(in_bank, 1)
end

@simulation begin
    @schedule at 0.0 visitor(4.0)
    @schedule at 1.0 visitor(1.0)
    start_simulation()
end

in_bank.stats.mean                    # 5 visitor-time-units over 4 time units
```

```
1.25
```

- `Var(x)` weights each value by how long it lasts, as for a queue length.
- `Var(x; data = :tally)` records each value once, as for waiting times.
- Add `history = true` to keep every value, for plotting.
- Read the value with `v[]`, and set it with `v[] = x`, `increment!(v, dx)` or
  `decrement!(v, dx)`. `v.value` is the same as `v[]`.
- Read the statistics with `v.stats.mean`, `.variance`, `.stddev`, `.min`,
  `.max` and `.n`, during or after the simulation, or print them all with
  `print_stats(v)`. For time-weighted variables, `n` is the time covered.

## Plotting

`plot_history(v)` plots a variable's history. Time-weighted values are shown
as a step plot over time, and tallied values as a histogram. Plotting comes
from a package extension, so EventLoom doesn't depend on Plots.jl. Load Plots
to turn it on:

```julia
using Plots

queue = Var(0; history = true)

@process arrival(d) begin
    increment!(queue, 1)
    work(d)
    decrement!(queue, 1)
end

@simulation begin
    for (t, d) in ((0.0, 4.0), (1.0, 2.0), (2.0, 3.0))
        @schedule at t arrival(d)
    end
    start_simulation()
end

plot_history(queue; title = "Queue Length", file = "queue.png")
```

```
Displaying Queue Length plot
Writing Queue Length plot to file "queue.png"
```

`plot_history` always displays the plot, and the `file` keyword also saves it
to a file.

## Stopping a simulation

`stop_simulation(status)` stops the simulation at once, from an event or a
process. The rest of that event or process doesn't run, and neither does
anything still scheduled. `start_simulation()` returns the status, which is
`nothing` if you give none or if the run ends on its own:

```julia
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
```

```
0.0: tick 1
1.0: tick 2
2.0: tick 3
2.5: out of time
```

Here `status` is `false`. `EventLoom.succeed()` and `EventLoom.fail()` are
short for `stop_simulation(true)` and `stop_simulation(false)`. A process that
stops the simulation ends there.

To end a run at a given time, use `start_simulation(until = t)`. It runs
everything due up to and including `t` and sets the clock to `t`. Call it again
with a later time to carry on. `reset_stats!` starts the statistics of a
variable or resource again, so a model can warm up before you measure it:

```julia
@process client(tellers) begin
    @with_resource tellers begin
        work(3.0)
    end
end

@event arrivals(tellers) begin
    @schedule now client(tellers)
    @schedule in 2.0 arrivals(tellers)
end

tellers = Resource(2, "tellers")
@simulation begin
    @schedule at 0.0 arrivals(tellers)
    start_simulation(until = 100.0)       # warm up
    reset_stats!(tellers)
    start_simulation(until = 1100.0)      # measure for 1000 time units
end

tellers.allocated.stats.mean              # tellers busy, on average
```

```
1.5
```

## Many runs

A Monte Carlo simulation runs a model many times with different random numbers,
and gathers statistics over the runs. Give each run its own `@simulation`, and
make its random number generators with `seed`, which combines several numbers,
such as the number of the run and of the process. Every run is then different
but repeatable:

```julia
using Random

@process errand(run) begin
    rng = MersenneTwister(seed(run, 1))
    work(1.0 + rand(rng))                 # takes between 1 and 2
    work(1.0 + rand(rng))
end

times = Var{Float64}(data = :tally)
for run in 1:1000
    times[] = @simulation begin
        @schedule at 0.0 errand(run)
        start_simulation()
        current_time()
    end
end

println("Mean time: ", round(times.stats.mean; digits = 1))
```

```
Mean time: 3.0
```

Do the runs one after another: simulations can't run at the same time on
different threads. The open-loop and closed-loop bank models in
[Examples](#examples) do 10,000 runs each.

## Tracing

Turn on tracing to print every event as it runs and every change in a
process's state, with the time:

```julia
@process worker() begin
    work(1.5)
end

@simulation begin
    current_trace!(true)
    @schedule at 0.0 worker()
    start_simulation()
end
```

```
    0.000: Process worker() [active]
    0.000: Process worker() [working]
    1.500: Process worker() [active]
    1.500: Process worker() [terminated]
```

## API

| | |
|---|---|
| Modeling | `@event`, `@activity`, `@process`, `@schedule`, `@simulation`, `@with_resource`, `Event`, `Activity`, `Process`, `Simulation` |
| Running | `start_simulation`, `stop_simulation`, `current_time`, `current_trace`, `current_trace!` |
| Process control | `work`, `hold`, `suspend`, `interrupt`, `resume`, `cancel` |
| Messages | `@send`, `@accept`, `@select` |
| Resources | `Resource`, `request`, `release` |
| Statistics | `Var` (or `Variable`), `ActivityStats`, `ProcessStats`, `increment!`, `decrement!`, `print_stats`, `reset_stats!`, `plot_history` |
| Information | `greet` |
| Random numbers | `seed` |

Everything else is reachable as `EventLoom.name`, but may change without
notice. That includes:

- the FIFO, LIFO and priority queues, `EventLoom.Queue`, `EventLoom.LifoQueue`
  and `EventLoom.PriorityQueue`. They aren't exported because their
  names clash with DataStructures.jl.
- `EventLoom.succeed` and `EventLoom.fail`.
- `EventLoom.current_process` and the process store, which lets a process keep
  its own data. The harbor example uses both.

## Examples

| Example | What it shows |
|---|---|
| [Process-Based-Bank-Model.jl](examples/Process-Based-Bank-Model.jl) | The bank above, with Distributions.jl for the random times and plots of the results |
| [Event-Based-Bank-Model.jl](examples/Event-Based-Bank-Model.jl) | The same bank written with events only: arrivals, services and departures, with the tellers and a FIFO queue managed by hand |
| [Activity-Based-Bank-Model.jl](examples/Activity-Based-Bank-Model.jl) | The same bank written with activities only: the time between arrivals, and the service, which waits with `@when` for a teller. It gives the same results as the event-based model |
| [Mixed-Bank-Model.jl](examples/Mixed-Bank-Model.jl) | The same bank with events for the arrivals and processes for the customers, who use a `Resource` for the tellers |
| [Open-Loop-Bank-Model.jl](examples/Open-Loop-Bank-Model.jl) | The same bank with unlimited tellers, run 10,000 times to find how many tellers are needed for no customer to wait: an open-loop Monte Carlo model, with a nested `@simulation` for each run |
| [Closed-Loop-Bank-Model.jl](examples/Closed-Loop-Bank-Model.jl) | The same bank with two tellers, run 10,000 times to find how long customers wait on average: a closed-loop Monte Carlo model, to compare with the open-loop one |
| [Harbor-Model.jl](examples/Harbor-Model.jl) | Ships sharing two cranes at a dock. A ship arriving or leaving interrupts the docked ship and resumes it with its remaining time doubled or halved |
| [Simple-Send-Accept.jl](examples/Simple-Send-Accept.jl) | Ten processes sharing a lock server process, with `@send` and `@accept` passing `lock()` and `unlock()` messages |
| [Simple-Send-Accept-With-Arguments.jl](examples/Simple-Send-Accept-With-Arguments.jl) | The same lock, with an argument in the message: each process sends its name, and the lock process prints who gets the lock |
| [Simple-Send-Accept-With-Return-Value.jl](examples/Simple-Send-Accept-With-Return-Value.jl) | The same lock, with a message that returns a value: each process sends its number, and gets back a string saying that it has the lock |
| [Select-Accept-With-State.jl](examples/Select-Accept-With-State.jl) | The same lock, written with `@select`: the lock server keeps track of whether the lock is held, and accepts `lock()` or `unlock()` accordingly |
| [Select-Accept-With-Process-Check.jl](examples/Select-Accept-With-Process-Check.jl) | The same lock, which only the process that holds it can release: the lock server compares `caller` with the process it gave the lock to, and refuses any other |
| [Select-Accept-Bounded-Buffer.jl](examples/Select-Accept-Bounded-Buffer.jl) | A producer and a consumer sharing a buffer with limited space. `@select` accepts `put` while there is room and `take` while there is something to take |

The first four bank models follow the process-based, event-based and
activity-based approaches, and a mix of processes and events, described in the
[Background](https://mdouglaswilliams.github.io/EventLoom.jl/dev/background/#Approaches-to-discrete-event-simulation)
page. The open-loop and closed-loop models each take around 20 seconds.

Each example is seeded, so it gives the same results every run. The examples
need Distributions and Plots. To run one, open Julia in the repository's root
folder and set up a temporary environment in the package REPL:

```julia
pkg> activate --temp
pkg> dev .
pkg> add Distributions Plots
```

Then press Backspace to return to the Julia prompt and run the example:

```julia
include("examples/Process-Based-Bank-Model.jl")
```

## Development

Run the tests from the repository's root folder, in the package REPL:

```julia
pkg> activate .
pkg> test
```

The tests include plotting, so the first run installs Plots. CI runs them on
Julia 1.10 and the latest release, on Linux and Windows, for every pull
request. It also runs every model in [examples/](examples/), to check that none
of them fails.

The documentation, a manual and an API reference built with
[Documenter.jl](https://documenter.juliadocs.org), is in [docs/](docs/). Build
it from the repository's root folder with Julia 1.11 or later:

```
julia --project=docs -e 'using Pkg; Pkg.instantiate()'
julia --project=docs docs/make.jl
```

Then open `docs/build/index.html`. The build runs every example in the
manual, so an example that breaks fails the build. CI builds the
documentation for every pull request.

[benchmark/event_list.jl](benchmark/event_list.jl) times the run loop with
different numbers of pending events, and the cost of creating an event. Run it
from the repository's root folder, and compare results on the same machine
only:

```
julia --project=. benchmark/event_list.jl
```

Julia loads a package once per session, so changes to EventLoom's source don't
show up in a session that has already loaded it. Load
[Revise.jl](https://github.com/timholy/Revise.jl) first, with `using Revise`,
to pick up changes as you make them. Otherwise, restart Julia.

[CHANGELOG.md](CHANGELOG.md) lists what changed in each release.

## Use of AI

EventLoom was developed with [Claude Code](https://claude.com/claude-code), an
AI coding tool, which wrote much of the code, tests and documentation. The
commits it contributed to name it as a co-author.

## License

EventLoom is released under the MIT License. See [LICENSE.md](LICENSE.md).
