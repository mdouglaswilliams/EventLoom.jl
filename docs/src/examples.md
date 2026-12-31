# Examples

The repository's [`examples`](https://github.com/mdouglaswilliams/EventLoom.jl/tree/main/examples)
folder has complete models:

| Example | What it shows |
|---|---|
| [Process-Based-Bank-Model.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Process-Based-Bank-Model.jl) | A bank with two tellers, built from processes and a [`Resource`](@ref), with Distributions.jl for the random times and plots of the results |
| [Event-Based-Bank-Model.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Event-Based-Bank-Model.jl) | The same bank written with events only: arrivals, services and departures, with the tellers and a FIFO queue managed by hand |
| [Activity-Based-Bank-Model.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Activity-Based-Bank-Model.jl) | The same bank written with activities only: the time between arrivals, and the service, which waits with `@when` for a teller. It gives the same results as the event-based model |
| [Mixed-Bank-Model.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Mixed-Bank-Model.jl) | The same bank with events for the arrivals and processes for the customers |
| [Open-Loop-Bank-Model.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Open-Loop-Bank-Model.jl) | The same bank with unlimited tellers, run 10,000 times to find how many tellers are needed for no customer to wait: an open-loop Monte Carlo model, with a nested `@simulation` for each run |
| [Closed-Loop-Bank-Model.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Closed-Loop-Bank-Model.jl) | The same bank with two tellers, run 10,000 times to find how long customers wait on average: a closed-loop Monte Carlo model, to compare with the open-loop one |
| [Harbor-Model.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Harbor-Model.jl) | Ships sharing two cranes at a dock. A ship arriving or leaving interrupts the docked ship and resumes it with its remaining time doubled or halved |
| [Harbor-Model-Messages.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Harbor-Model-Messages.jl) | The same harbor, with messages instead of `interrupt`, `resume` and `suspend`: the harbor master is a process that gives each ship its cranes with a message, and each ship keeps track of the work it has left in an `@select` that ends, with `@else`, when it finishes. It gives the same results as Harbor-Model.jl |
| [Ingot-Furnace-Model.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Ingot-Furnace-Model.jl) | Ingot heating in a furnace with seven pits: each ingot heats continuously, by a differential equation, until it reaches its final temperature (see [Continuous models](manual/continuous.md)). Ported from the Racket Simulation Collection |
| [Ingot-Furnace-Model-2a.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Ingot-Furnace-Model-2a.jl) | The same furnace, integrated with fixed steps of one minute instead of adaptive steps (see [Integration settings](manual/continuous.md#Integration-settings)). The results agree closely, and the temperature plots are smooth |
| [Ingot-Furnace-Model-2b.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Ingot-Furnace-Model-2b.jl) | The same furnace, with adaptive steps that are never longer than a minute (`max_step`; see [Integration settings](manual/continuous.md#Integration-settings)). The results agree closely with the other two |
| [Ingot-Furnace-Model-3.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Ingot-Furnace-Model-3.jl) | A furnace that heats up: a furnace process heats the furnace's temperature continuously, and each ingot heats towards the furnace's temperature at that moment, so their equations are integrated together |
| [Ingot-Furnace-Model-3-Graphical.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Ingot-Furnace-Model-3-Graphical.jl) | The furnace that heats up, run from a GLMakie window: every 100th ingot's temperature, the final temperature histogram and the furnace utilization history, all updated as ingots leave, the report at the end, and below them a progress bar that a [monitor](manual/running.md#Monitoring-a-run) moves, a box for the random seed, and a Run button. It needs GLMakie; without a display (in CI) it prints the report |
| [Interacting-Particles.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Interacting-Particles.jl) | Particles that attract each other, 20 to 40 at first and as many as 200, set with a slider, drawn live in a GLMakie window as they move: each is a process with continuous position and velocity, and a [monitor](manual/running.md#Monitoring-a-run) draws their paths after each step. It needs GLMakie; without a display (in CI) it runs without the window. Ported from the Racket Simulation Collection |
| [Simple-Send-Accept.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Simple-Send-Accept.jl) | Ten processes sharing a lock server process, with `@send` and `@accept` passing `lock()` and `unlock()` messages (see [Messages between processes](manual/messages.md)) |
| [Simple-Send-Accept-With-Arguments.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Simple-Send-Accept-With-Arguments.jl) | The same lock, with an argument in the message: each process sends its name, and the lock process prints who gets the lock |
| [Simple-Send-Accept-With-Return-Value.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Simple-Send-Accept-With-Return-Value.jl) | The same lock, with a message that returns a value: each process sends its number, and gets back a string saying that it has the lock |
| [Select-Accept-With-State.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Select-Accept-With-State.jl) | The same lock, written with `@select`: the lock server keeps track of whether the lock is held, and accepts `lock()` or `unlock()` accordingly |
| [Select-Accept-With-Process-Check.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Select-Accept-With-Process-Check.jl) | The same lock, which only the process that holds it can release: the lock server compares `caller` with the process it gave the lock to, and refuses any other |
| [Select-Accept-Bounded-Buffer.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Select-Accept-Bounded-Buffer.jl) | A producer and a consumer sharing a buffer with limited space. `@select` accepts `put` while there is room and `take` while there is something to take |
| [Select-Send-With-Timeout.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Select-Send-With-Timeout.jl) | The same lock as Simple-Send-Accept.jl, with impatient processes: `@select` with a `@send` branch and an `@else` branch takes a `lock()` message back if the lock server hasn't accepted it by the process's deadline (see [Messages between processes](manual/messages.md)) |

Here is Interacting-Particles.jl running, as Run draws it with the window's
defaults (seed 42, and 20 to 40 particles, which gives 33), at the window's speed:

![Particles that attract each other, drawn as they move](figures/interacting-particles.gif)

And here is Ingot-Furnace-Model-3-Graphical.jl, as Run draws it with the
window's default seed, 42, at the window's speed: the plots grow as ingots
leave, and the report appears at the end of the run:

![The ingot furnace window: plots that grow as ingots leave, then the report](figures/ingot-furnace.gif)

The first four bank models follow the process-based, event-based and
activity-based approaches, and a mix of processes and events, described in
[Approaches to discrete-event simulation](background.md#Approaches-to-discrete-event-simulation).
[The bank example in EventLoom](background.md#The-bank-example-in-EventLoom)
is a small, deterministic version of the same bank that you can check by hand.

The open-loop and closed-loop models are Monte Carlo simulations, which
[Many runs](manual/running.md#Many-runs) introduces. Each takes around 20
seconds.

Each example is seeded, so it gives the same results every run. The two with a
window have a box to change the seed. Most examples need
Distributions and Plots. The two with a window, the graphical furnace and the
interacting particles, need GLMakie instead of Plots (see their headers). The
lock and buffer examples, whose names start with Simple-Send or Select, need
only Distributions. To run one, open Julia in the
repository's root folder and set up a temporary environment in the package
REPL, which you open by typing `]`:

```
pkg> activate --temp
pkg> dev .
pkg> add Distributions Plots
```

Then press Backspace to return to the Julia prompt and run the example:

```julia
include("examples/Process-Based-Bank-Model.jl")
```

## Without EventLoom

[Simple-Simulation.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Simple-Simulation.jl)
is a complete, simplified discrete-event simulation engine in about 100 lines,
with a small model of customers arriving and leaving. It doesn't use EventLoom:
it shows the methods EventLoom is built on, and [How it works](how-it-works.md)
walks through it.
