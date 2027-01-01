# EventLoom.jl

*Events and processes woven together*

[![Docs: stable](https://img.shields.io/badge/docs-stable-blue.svg)](https://mdouglaswilliams.github.io/EventLoom.jl/stable/)
[![Docs: dev](https://img.shields.io/badge/docs-dev-blue.svg)](https://mdouglaswilliams.github.io/EventLoom.jl/dev/)
[![CI](https://github.com/mdouglaswilliams/EventLoom.jl/actions/workflows/CI.yml/badge.svg)](https://github.com/mdouglaswilliams/EventLoom.jl/actions/workflows/CI.yml)
[![Coverage](https://codecov.io/gh/mdouglaswilliams/EventLoom.jl/branch/main/graph/badge.svg)](https://codecov.io/gh/mdouglaswilliams/EventLoom.jl)
[![Documentation](https://github.com/mdouglaswilliams/EventLoom.jl/actions/workflows/Documentation.yml/badge.svg)](https://github.com/mdouglaswilliams/EventLoom.jl/actions/workflows/Documentation.yml)
[![Julia 1.10+](https://img.shields.io/badge/julia-1.10%2B-9558B2.svg)](https://julialang.org/downloads/)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE.md)

EventLoom is a Julia package for discrete-event and continuous (hybrid)
simulation. You build a model from **events**, which happen at an instant,
**activities**, which take time, and **processes**, which run over time and are
written as ordinary sequential code. Processes can share **resources**, such as
tellers in a bank, and send each other messages. A process can also **work
continuously**, with variables that change by differential equations between
events, such as the temperature of an ingot in a furnace. EventLoom collects
statistics, such as queue lengths and waiting times, as the simulation runs,
and a **monitor** can watch the run, for example to draw it in a window.

![Particles that attract each other, drawn as they move](docs/src/figures/interacting-particles.gif)

*[Interacting-Particles.jl](examples/Interacting-Particles.jl): 33 particles
that attract each other move continuously until each one dies, drawn by a
monitor in a GLMakie window. This is what Run gives with the window's
defaults: seed 42, and 20 to 40 particles.*

EventLoom is in early development, and the API may change.

## Installation

EventLoom needs Julia 1.10 or later. It is in the Julia General registry, so
install it in the package REPL, which you open by typing `]`:

```
pkg> add EventLoom
```

To try the latest changes, which haven't been released yet, use
`pkg> add EventLoom#main` instead, and read the
[development documentation](https://mdouglaswilliams.github.io/EventLoom.jl/dev/).

## Quick start

Two customers share one teller. Each is a process, which waits for the teller and
then takes 5 time units to be served:

```julia
using EventLoom

@process customer(name, tellers) begin
    println(current_time(), ": ", name, " arrives")
    @with_resource tellers begin
        work(5.0)
    end
    println(current_time(), ": ", name, " leaves")
end

tellers = Resource(1, "tellers")

@simulation begin
    @schedule at 0.0 customer("Ann", tellers)
    @schedule at 2.0 customer("Bob", tellers)
    start_simulation()
end

println("Mean wait: ", tellers.wait.stats.mean)
```

```
0.0: Ann arrives
2.0: Bob arrives
5.0: Ann leaves
10.0: Bob leaves
Mean wait: 1.5
```

## Documentation

The [documentation](https://mdouglaswilliams.github.io/EventLoom.jl/stable/) has much more:

- [Background](https://mdouglaswilliams.github.io/EventLoom.jl/stable/background/) introduces simulation, works through a small bank
  by hand and then in EventLoom, and explains why EventLoom is written in Julia.
- The manual covers each part of a model:
  [events](https://mdouglaswilliams.github.io/EventLoom.jl/stable/manual/events/),
  [activities](https://mdouglaswilliams.github.io/EventLoom.jl/stable/manual/activities/),
  [processes](https://mdouglaswilliams.github.io/EventLoom.jl/stable/manual/processes/),
  [messages](https://mdouglaswilliams.github.io/EventLoom.jl/stable/manual/messages/),
  [resources](https://mdouglaswilliams.github.io/EventLoom.jl/stable/manual/resources/),
  [statistics and plotting](https://mdouglaswilliams.github.io/EventLoom.jl/stable/manual/statistics/),
  [continuous models](https://mdouglaswilliams.github.io/EventLoom.jl/stable/manual/continuous/), and
  [running a simulation](https://mdouglaswilliams.github.io/EventLoom.jl/stable/manual/running/), many times if you need to.
- [How it works](https://mdouglaswilliams.github.io/EventLoom.jl/stable/how-it-works/) walks through a complete, simplified discrete-event simulation engine in about 100 lines, and compares it with EventLoom.
- [Examples](https://mdouglaswilliams.github.io/EventLoom.jl/stable/examples/) describes the complete models in
  [examples/](examples/), and how to run them.
- The [API reference](https://mdouglaswilliams.github.io/EventLoom.jl/stable/api/) lists every exported name.

[CHANGELOG.md](CHANGELOG.md) lists what changed in each release.

## Development

Run these from the repository's root folder:

| | |
|---|---|
| Tests | `julia --project=. -e 'using Pkg; Pkg.test()'` |
| Documentation, which needs Julia 1.11 or later | `julia --project=docs -e 'using Pkg; Pkg.instantiate()'`, then `julia --project=docs docs/make.jl` |
| Benchmark of the run loop | `julia --project=. benchmark/event_list.jl` |
| Benchmark of a whole model, the two-teller bank | `julia --project=. benchmark/bank_model.jl` |

CI runs the tests and the examples, and builds the documentation, for every pull
request. To pick up changes to the source without restarting Julia, load
[Revise.jl](https://github.com/timholy/Revise.jl) before EventLoom.

## Origins

EventLoom began as SimLynx under a new name, and has since been largely
rewritten and extended. SimLynx is a Julia reimplementation of the Racket
Simulation Collection by M. Douglas Williams and his students at the
University of Colorado Denver, released under the MIT License.
[Contributors.txt](Contributors.txt) lists the people who have contributed.

The general look and feel of EventLoom's syntax was inspired by SIMSCRIPT II.5,
a simulation language from CACI. Its implementation was not: none of it is
based on SIMSCRIPT's. SIMSCRIPT II.5 is described in Edward C. Russell,
*Building Simulation Models with SIMSCRIPT II.5* (CACI, 1999). Working
continuously, with `@work_continuously`, goes back to its extension for
continuous simulation, described in Abdel-Moaty M. Fayek, *Introduction to
Combined Discrete-Continuous Simulation Using SIMSCRIPT II.5* (CACI, 2002).

Messages between processes, with `@send`, `@accept` and `@select`, are based on
the rendezvous of the Ada programming language. It is described in the
[Ada Reference Manual](http://www.ada-auth.org/standards/22rm/html/RM-TOC.html),
sections 9.5.2, "Entries and Accept Statements", and 9.7, "Select Statements".

## Use of AI

EventLoom was developed from SimLynx with the help of
[Claude Code](https://claude.com/claude-code), an AI coding tool. Claude wrote
much of the code, tests and documentation, reviewed the code, and automated
much of the development workflow. The commits it contributed to, which so far
are all of them, name it as a co-author. M. Douglas Williams directed the
work and has reviewed all of the source code.

## License

EventLoom is released under the MIT License. See [LICENSE.md](LICENSE.md).
