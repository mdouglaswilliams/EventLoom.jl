# SimEngine.jl

SimEngine is a Julia package for discrete-event simulation. You build a model
from **events**, which happen at an instant, and **processes**, which run over
time and are written as ordinary sequential code. You schedule them on a
simulated clock, and **resources** and **variables** collect statistics such
as queue lengths and waiting times as the simulation runs.

!!! note
    SimEngine is in early development. The API may change, and the package
    isn't in the Julia General registry yet.

## Installation

SimEngine needs Julia 1.10 or later. Install it from GitHub in the package
REPL, which you open by typing `]`:

```
pkg> add https://github.com/mdouglaswilliams/SimEngine.jl
```

To check it, load it and print its banner, which shows the SimEngine and Julia
versions:

```@example index
using SimEngine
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
  simulation. It works through a small bank by hand and then in SimEngine, and
  shows where SimEngine fits.
- The **Manual** explains each part of a model, with examples:
  [events and scheduling](manual/events.md), [processes](manual/processes.md),
  [resources](manual/resources.md),
  [statistics and plotting](manual/statistics.md), and
  [running a simulation](manual/running.md), including stopping, tracing and
  doing many runs.
- **[Examples](examples.md)** lists the complete models in the repository.
- The **[API reference](api.md)** documents every exported name, and
  **[Internals](internals.md)** the parts that aren't exported.
