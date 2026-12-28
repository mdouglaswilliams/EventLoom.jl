# Events and scheduling

## Events

An event is something that happens at an instant of simulated time. Define one
with [`@event`](@ref), which defines a function. Calling the function creates
an [`Event`](@ref) without running it:

```@example events
using EventLoom

@event arrive(name) begin
    println(current_time(), ": ", name, " arrives")
end

e = arrive("Ann")
```

The event's name is the call with its argument values, with long ones shortened.
Tracing uses it (see
[Tracing](running.md#Tracing)). An event's signature can have typed, default,
slurped (`xs...`) and keyword arguments, like any function.

## Scheduling

[`@schedule`](@ref) puts an event, an [activity](activities.md) or a
[process](processes.md) on the simulation's clock:

| | Runs it |
|---|---|
| `@schedule at t f(...)` | at time `t` |
| `@schedule in dt f(...)` | `dt` time units from now |
| `@schedule now f(...)` | now, after anything already scheduled `now` |
| `@schedule immediate f(...)` | now, before everything else due now |

Nothing runs until [`start_simulation`](@ref) is called. It runs everything
scheduled in time order, and moves the clock, read with
[`current_time`](@ref), to each event's time as it runs it. You can't schedule
anything for a time earlier than the clock, and something scheduled for `Inf`
never runs.

Things scheduled with `at` or `in` for the same time run in the order they
were scheduled:

```@example events
@simulation begin
    @schedule at 1.0 arrive("Ann")
    @schedule at 1.0 arrive("Bob")
    @schedule at 0.5 arrive("Cat")
    start_simulation()
end
```

## Events that schedule events

An event can schedule other events, including another of itself, so a model
can keep itself going:

```@example events
@event tick(i) begin
    println(current_time(), ": tick ", i)
    i < 3 && @schedule in 1.0 tick(i + 1)
end

@simulation begin
    @schedule at 0.0 tick(1)
    start_simulation()
end
```

Things scheduled `now` or `immediate` go on a separate now list, which runs
before anything else due at the current time. So something scheduled `now`
runs before things that were scheduled with `at` or `in` for the current time
and haven't run yet. `now` and `immediate` differ only when more than one thing
is on the now list:

```@example events
@event say(word) begin
    println(word)
end

@event announce() begin
    @schedule now say("second")
    @schedule immediate say("first")
end

@simulation begin
    @schedule at 0.0 announce()
    start_simulation()
end
```

Events suit things that take no time, such as an arrival. For something that
takes time, such as a customer being served, an [activity](activities.md) or a
[process](processes.md) is usually simpler.
