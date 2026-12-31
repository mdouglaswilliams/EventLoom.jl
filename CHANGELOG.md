# Changelog

Changes that affect models are listed here for each release. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). Until 1.0.0, a new minor version,
such as 0.2.0, can break existing models.

## [Unreleased]

## [0.2.2] - 2026-12-30

A bug fix and a new example. Models written for 0.2.1 run unchanged.

- Printing or tracing a process, event or activity whose arguments hold it, such
  as a list of all the processes, no longer overflows the stack.
- A new example, Harbor-Model-Messages.jl: the harbor model with messages between
  processes, `@send`, `@accept` and `@select` with `@else`, instead of `interrupt`,
  `resume` and `suspend`.
- The manual explains how processes that send to each other can wait for ever,
  and says more exactly what `@else now` does.

## [0.2.1] - 2026-12-30

Deadlines for messages. Models written for 0.2.0 run unchanged.

- `@select` can end with an `@else` branch, as in the Racket Simulation
  Collection's `select`: `@else now`, `@else in delay` or `@else at time`. If no
  open branch has a message by then, the `@else` branch runs instead.
- An `@select` whose only branch starts with `@send` gives the sender a
  deadline, set by its `@else` branch. If the message hasn't been accepted by
  then, it is taken back, and the `@else` branch runs instead. The new example
  Select-Send-With-Timeout.jl uses it.
- The event-based bank example marks a teller busy as soon as an arrival takes
  it, so two customers arriving at the same time can't both take it.
- The graphical ingot furnace and interacting particles examples have a Seed
  box beside the Run button. The furnace's histogram and utilization history
  update as each ingot leaves, and the particles window has a slider for the
  number of particles.

## [0.2.0] - 2026-12-27

Continuous (hybrid) simulation. Models written for 0.1.0 run unchanged.

- Continuous simulation: `Variable(x; continuous = true)`, `@work_continuously`
  and `integration!`, and the ingot furnace examples. The time-weighted
  statistics of a continuous variable use the trapezoid rule over each step,
  and a waiting activity starts when its `@when` condition becomes true during
  integration.
- Monitors: `monitor!(f)` sets a function that the simulation calls after each
  event, process step and integration step, to watch the run; and the
  interacting particles example, which draws a live GLMakie window with it.
- `history_data` gives the times and values of a variable's history, to plot
  it in another way than `plot_history` does.

## [0.1.0] - 2026-12-14

The first release.

- Events, activities and processes: `@event`, `@activity`, `@process` and
  `@schedule`.
- Process control: `work`, `hold`, `suspend`, `interrupt`, `resume` and
  `cancel`.
- Resources, with several units, priorities and patience: `Resource`,
  `@with_resource`, `request` and `release`.
- Messages between processes: `@send`, `@accept` and `@select`.
- What is still waiting after a run: `waiting_processes` and `waiting_activities`.
- Statistics: `Variable`, `ActivityStats` and `ProcessStats`, with plots of
  their histories when Plots.jl is loaded.
- Runs: `@simulation`, which can be nested, `start_simulation`, with an `until`
  time, and `stop_simulation`.

The package was called SimEngine before this release.

[0.2.2]: https://github.com/mdouglaswilliams/EventLoom.jl/releases/tag/v0.2.2
[0.2.1]: https://github.com/mdouglaswilliams/EventLoom.jl/releases/tag/v0.2.1
[0.2.0]: https://github.com/mdouglaswilliams/EventLoom.jl/releases/tag/v0.2.0
[0.1.0]: https://github.com/mdouglaswilliams/EventLoom.jl/releases/tag/v0.1.0
