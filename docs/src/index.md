# EventLoom.jl

*Events and processes woven together*

EventLoom is a Julia package for discrete-event and continuous (hybrid)
simulation. You build a model from **events**, which happen at an instant,
**activities**, which have a start, a duration and a stop, and **processes**,
which run over time and are written as ordinary sequential code. You schedule
them on a simulated clock, and **resources** and **variables** collect
statistics such as queue lengths and waiting times as the simulation runs.

!!! note
    EventLoom is in early development, and the API may change.

## Installation

EventLoom needs Julia 1.10 or later. It is in the Julia General registry, so
install it in the package REPL, which you open by typing `]`:

```
pkg> add EventLoom
```

To try the latest changes, which haven't been released yet, use
`pkg> add EventLoom#main` instead.

The package was called SimEngine until December 2026. If you installed it
under that name, remove it first with `pkg> rm SimEngine`, and change
`using SimEngine` to `using EventLoom` in your models.

To check it, load it and print its banner, which shows the EventLoom and Julia
versions:

```@example index
using EventLoom
greet()
```

## Quick start

An event is a function defined with [`@event`](@ref). Calling it creates the
event without running it, and [`@schedule`](@ref) sets the time it runs:

```@example index
@event arrive(name) begin
    println(current_time(), ": ", name, " arrives")
end

@simulation begin
    @schedule at 1.0 arrive("Ann")
    @schedule in 2.5 arrive("Bob")
    start_simulation()
end
```

[`@simulation`](@ref) runs its body in a new simulation, with the clock at 0,
and returns the body's value. [`start_simulation`](@ref) runs everything
scheduled, in time order, until nothing is left or the simulation is stopped.

## Where next

- New to simulation? **[Background](background.md)** introduces modeling and
  simulation, the kinds of simulation and the approaches to discrete-event
  simulation. It works through a small bank by hand and then in EventLoom, and
  shows where EventLoom fits.
- The **Manual** explains each part of a model, with examples:
  [events and scheduling](manual/events.md),
  [activities](manual/activities.md), [processes](manual/processes.md),
  [messages](manual/messages.md), [resources](manual/resources.md),
  [statistics and plotting](manual/statistics.md),
  [continuous models](manual/continuous.md), and
  [running a simulation](manual/running.md), including stopping, tracing and
  doing many runs.
- **[How it works](how-it-works.md)** walks through a complete, simplified
  discrete-event simulation engine in about 100 lines, for readers who want to
  know what happens inside one, and compares it with EventLoom.
- **[Examples](examples.md)** lists the complete models in the repository.
- The **[API reference](api.md)** documents every exported name, and
  **[Internals](internals.md)** the parts that aren't exported.
