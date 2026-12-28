# Statistics and plotting

## Variables

A [`Var`](@ref Variable), short for `Variable`, holds a value and keeps
statistics on it as it changes. Both names work everywhere.
Read the value with `v[]`, and set it with `v[] = x`, [`increment!`](@ref) or
[`decrement!`](@ref). (`v.value` is the same as `v[]`.)

```@example statistics
using EventLoom

in_bank = Var(0)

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

in_bank.stats.mean      # 5 visitor-time-units over 4 time units
```

There are two kinds of data:

- **Time-weighted**, the default (`data = :accumulate`). Each value counts for
  as long as it lasts, which suits a level such as a queue length. A value that is
  replaced at once, and so lasts no time, isn't counted, even in `min` and `max`.
- **Tallied** (`data = :tally`). Each value counts once, which suits
  measurements such as waiting times.

```@example statistics
waits = Var{Float64}(data = :tally)

@simulation begin
    for w in (2.0, 4.0, 9.0)
        waits[] = w
    end
end

(waits.stats.n, waits.stats.mean, waits.stats.max)
```

Create a tallied variable without a value, as here. A value you give it, as in
`Var(0.0; data = :tally)`, counts as the first observation.

A variable keeps its value type: `Var(0)` holds integers, so use `Var(0.0)` or
`Var{Float64}(0)` for real numbers.

[Resources](resources.md#Statistics) keep their own statistics in variables, and
so do [activities](activities.md#Statistics), in an [`ActivityStats`](@ref), and
[processes](processes.md#Statistics), in a [`ProcessStats`](@ref).

A [continuous variable](continuous.md#Continuous-variables) is time-weighted too.
It changes all the time, but its statistics and history are kept from its value
after each integration step, recorded at the middle of the step, which counts
the values by the trapezoid rule. Its history is a staircase. See
[Statistics](continuous.md#Statistics) on the Continuous models page.

## Reading the statistics

`v.stats` has `min`, `max`, `n`, `mean`, `variance` and `stddev`. They can be
read during the simulation or after it ends, and [`print_stats`](@ref) prints
them all. For time-weighted data, `n` is the time covered. `variance` and
`stddev` are those of the values themselves (they divide by `n`, not `n - 1`):

```@example statistics
print_stats(in_bank; title = "People in the bank")
```

Read `v.stats` each time you need it. If you keep it, as in `s = v.stats`, then `s`
can be out of date, because it is brought up to date only when `v` is next set, or
`v.stats` is read again.

A variable used in several simulations, one after another, gathers the data of
all of them. To keep the runs apart, for example when you run a model again
after changing it, create new variables and resources for each run.

!!! note
    If a [nested](running.md#Simulations) simulation is the first to use a variable
    that was made outside both simulations, the time of the outer one before that
    isn't counted. To count it, read `v.stats` in the outer simulation first, or
    create the variable there.

To leave out a warm-up period, start the statistics again with
[`reset_stats!`](@ref) (see [Warming up](running.md#Warming-up)).

## History and plotting

Create a variable with `history = true` to keep every value, and draw them
with [`plot_history`](@ref). Time-weighted values are drawn as a step plot
over time, and tallied values as a histogram.

Plotting comes from a package extension, so EventLoom doesn't depend on
Plots.jl. Load Plots to turn it on:

```@example statistics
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

plot_history(queue; title = "Queue Length")
```

```@example statistics
Plots.current() # hide
```

`plot_history` always displays the plot. Its `file` keyword also saves it to a
file, such as `file = "queue.png"`.

## Using the history data

To draw a history in another way, or with another plotting package, get its
data with [`history_data`](@ref). For time-weighted data it gives the time each
value began and the values, with the last value repeated at the end, so the
two arrays have the same length and make a step plot directly:

```@example statistics
h = history_data(queue)
(h.times, h.values)
```

For tallied data it gives only the values, in the order they were recorded.
With Makie, for example, `stairs(h.times, h.values; step = :post)` draws a
time-weighted history, and `hist(h.values)` a tallied one.
