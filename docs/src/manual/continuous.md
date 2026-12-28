# Continuous models

Some quantities change all the time, not only at events: the temperature of an
ingot in a furnace, or the level of a tank that is filling. In EventLoom, a
process can **work continuously**. Its continuous variables then change by
differential equations, while other events and processes run, until a condition
becomes true. A model can mix this with everything else in the manual.

## A cooling cup of coffee

A cup of coffee at 90 degrees cools in a room at 20 degrees, at a rate
proportional to the difference. The process waits until it is down to 40
degrees:

```@example continuous
using EventLoom

@process coffee() begin
    temp = Variable(90.0; continuous = true)
    @work_continuously until temp[] <= 40.0 begin
        temp.dt = -0.1 * (temp[] - 20.0)
    end
    println("Ready at ", round(current_time(), digits = 2), " minutes, at ",
            round(temp[], digits = 2), " degrees")
    println("Mean temperature ", round(temp.stats.mean, digits = 2))
end

@simulation begin
    @schedule at 0.0 coffee()
    start_simulation()
end
```

The exact time is `log(70 / 20) / 0.1`, about 12.53 minutes. The mean is a
little less accurate; see [Statistics](#Statistics).

## Continuous variables

`Variable(x; continuous = true)` makes a continuous variable. It is a
`Variable{Float64}`, and `x` is converted to `Float64`. Its data is
time-weighted: `data` must be `:accumulate`, the default. The `history` and
`stats` keywords work as for any [variable](statistics.md#Variables).

A continuous variable belongs to the process that creates it, so it can only be
made within a process. It is integrated while that process works continuously.
At other times it holds its value. Any code can read it with `v[]`, including
other processes.

## Working continuously

```julia
@work_continuously until condition begin
    v.dt = ...
end
```

The body gives the derivative of each variable with `v.dt = x`. A derivative can
only be set there, and can't be read. A variable whose derivative the body
doesn't set has derivative 0, so it doesn't change.

All the processes working continuously are integrated together, as one system,
with the Runge–Kutta–Fehlberg 4(5) method. A body can read the variables of the
others, so their equations can be coupled. Integration stops exactly at the time
of each event, and then carries on.

The process continues at the time `condition` becomes true. EventLoom finds that
time within the step where it happens, to about 1e-10 of the step, so the
condition always holds when the process continues. If it already holds, the
process continues at once. The condition is tested at the end of each step, so
one that holds only briefly within a step can be missed. A shorter
[`max_step`](#Integration-settings) makes that less likely.

Without a condition, the process works continuously for ever:

```julia
@work_continuously begin
    level.dt = inflow - outflow
end
```

The `@when` condition of a [waiting
activity](activities.md#Waiting-for-a-condition) is watched in the same way: the
activity starts at the time its condition becomes true, found as for `until`.
The guards of [`@select`](@ref) aren't: they are checked only once, when the
process reaches it (see [Choosing between
messages](messages.md#Choosing-between-messages)).

With no events left, no condition to wait for, no waiting activity and no
`until` time, the run ends. With `until` (see [`start_simulation`](@ref)),
integration carries on to that time. A condition that never becomes true keeps
a run with no `until` going for ever. That includes a `@when` condition that
only depends on variables that aren't continuous, so give such a model an
`until` time.

## The body and the condition

The integrator calls the body and the condition many times, at trial times and
values. So the body should only compute derivatives, and the condition should
only test. Neither should schedule anything, wait or set variables. EventLoom
doesn't check this. Both can read variables and [`current_time`](@ref). A
variable's `stats` and `history` read there are as of its last record, at the
last accepted step or setting, not at the trial time. So a condition such as
`until level.stats.mean >= 5.0` on an ordinary variable sees a new mean only
when the variable is set, and on a continuous one only after each step.

If either throws an exception, the process fails. Its `finally` blocks run,
[`@with_resource`](@ref) gives back its units, and the run stops with a
[`EventLoom.ProcessError`](@ref EventLoom.ProcessError) that holds the original
exception. A `try` around `@work_continuously` usually catches not that
exception itself, but an internal wrapper whose `exception` field is the
original. When the condition throws as the process itself checks it, before the
first step or on resume, the `try` catches the original exception.

[`stop_simulation`](@ref) in either one stops the run. But if the condition
calls it when the process itself checks it, before the first step or on resume,
it ends the process, as anywhere in a process body, rather than pausing the run.

The run also stops with an error if the integration fails: a value or derivative
isn't finite, or the error can't be kept within the tolerances.

## Sudden changes

An event, or another process, can set a continuous variable. The integration
carries on from the new value. Here cold milk is added after 5 minutes:

```@example continuous
@event add_milk(temp) begin
    temp[] -= 15.0
end

@process white_coffee() begin
    temp = Variable(90.0; continuous = true)
    @schedule in 5.0 add_milk(temp)
    @work_continuously until temp[] <= 40.0 begin
        temp.dt = -0.1 * (temp[] - 20.0)
    end
    println("Ready at ", round(current_time(), digits = 2), " minutes")
end

@simulation begin
    @schedule at 0.0 white_coffee()
    start_simulation()
end
```

## Coupled processes

A body can read a variable of another process that works continuously, and the
two are integrated together. Here a stove heats up towards 250 degrees, and a
pot of water on it heats at a rate that depends on how much hotter the stove is.
The stove makes its variable and starts the pot with it:

```@example continuous
@process pot(stove) begin
    water = Variable(20.0; continuous = true)
    @work_continuously until water[] >= 100.0 begin
        water.dt = 0.05 * (stove[] - water[])
    end
    println("Boiling at ", round(current_time(), digits = 2),
            " minutes, with the stove at ", round(stove[], digits = 1), " degrees")
    stop_simulation()
end

@process stove() begin
    plate = Variable(20.0; continuous = true)
    @schedule now pot(plate)
    @work_continuously begin
        plate.dt = 0.2 * (250.0 - plate[])
    end
end

@simulation begin
    @schedule at 0.0 stove()
    start_simulation()
end
```

The stove works continuously for ever, so the pot stops the run. Without
[`stop_simulation`](@ref), or an `until` time, the run would never end. A model
whose processes start at different times can keep the shared variable in a
global, as
[Ingot-Furnace-Model-3.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Ingot-Furnace-Model-3.jl)
does.

## Interrupting and cancelling

While it works continuously, a process has the state `:working`.

- [`interrupt`](@ref) takes it out of the integration, and its variables keep
  their values. [`resume`](@ref) lets it carry on from there.
- [`cancel`](@ref) ends it, running its `finally` blocks.
- It can't be scheduled with [`@schedule`](@ref).

After [`stop_simulation`](@ref), or a run to an `until` time, a later
[`start_simulation`](@ref) carries on integrating.

## Integration settings

By default the step sizes are adaptive: the error of each variable in a step is
kept within `abstol + reltol * |v|`. [`integration!`](@ref) changes the settings
of the current simulation. Call it in the [`@simulation`](@ref) body, before the
run.

| Keyword | Default | Meaning |
|:--------|:--------|:--------|
| `step` | `nothing` | A number makes every step that size, or `max_step` if that is shorter, instead of adaptive steps |
| `max_step` | `Inf` | The longest step |
| `abstol` | `1e-6` | The absolute error allowed in a step |
| `reltol` | `0.0` | The relative error allowed in a step |
| `initial_step` | `1e-6` | The first adaptive step |

A step is shortened when needed to land on the time of an event or of a
condition becoming true.

## Statistics

After each step, each variable's new value is recorded at the middle of the
step, as if the variable had been set then. So its statistics count the value
the step started with for the first half of the step, and the new value for the
second half: the trapezoid rule. Its history is a staircase, with the stairs at
the middle of each step. Adaptive steps can be long, which makes a plot coarse
and the mean a little less accurate. For the coffee, the mean above is 59.94,
and the exact mean is 59.91. A shorter `max_step` helps both:

```@example continuous
@simulation begin
    integration!(max_step = 0.1)
    @schedule at 0.0 coffee()
    start_simulation()
end
```

## Examples

The repository has six continuous models (see [Examples](../examples.md)):

- [Ingot-Furnace-Model.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Ingot-Furnace-Model.jl)
  has ingots arriving at a furnace with seven pits. Each one heats continuously
  until it reaches its final temperature.
- [Ingot-Furnace-Model-2a.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Ingot-Furnace-Model-2a.jl)
  and [Ingot-Furnace-Model-2b.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Ingot-Furnace-Model-2b.jl)
  integrate the same model with fixed steps, and with adaptive steps of at most
  a minute.
- [Ingot-Furnace-Model-3.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Ingot-Furnace-Model-3.jl)
  has a furnace that heats up, as in [Coupled processes](#Coupled-processes), and
  [Ingot-Furnace-Model-3-Graphical.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Ingot-Furnace-Model-3-Graphical.jl)
  runs it from a window.
- [Interacting-Particles.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Interacting-Particles.jl)
  has particles that attract each other, drawn in a window as they move.
