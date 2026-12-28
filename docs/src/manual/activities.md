# Activities

An activity is something that takes time, such as a customer being served. It
has three parts: a start, a duration and a stop. Define one with
[`@activity`](@ref), which defines a function, as `@event` does:

```@example activities
using EventLoom

@activity service(customer, idle) begin
    @start begin
        teller = pop!(idle)
        println(current_time(), ": ", teller, " starts serving ", customer)
    end
    @duration teller == "Sue" ? 3.0 : 5.0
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

Calling the function creates an [`Activity`](@ref), and [`@schedule`](@ref) sets
when it starts. Then:

1. The `@start` section runs.
2. The `@duration` expression is worked out. It can be any expression, such as a
   random number, and can't be negative.
3. The `@stop` section runs that much later.

Variables set in the start section, such as `teller`, can be used in the other
two. Each activity has its own, if you define the activity at the top level of a
file or module, as here. Inside a function, take care with names: see
[Models inside a function](processes.md#Models-inside-a-function).

`@start` and `@stop` can be left out, so an activity that only lets time pass is

```@example activities
@activity delay(d) begin
    @duration d
end
nothing # hide
```

## A bank with activities

Activities can start other activities. Here the stop of one service starts the
next if anyone is waiting, so the model needs no departure event:

```@example activities
using EventLoom: Queue, enqueue!, dequeue!
using Random
Random.seed!(42)

free = Ref(2)                                  # tellers free
line = Queue{Int}()                            # customers waiting

@activity serve(customer) begin
    @start free[] -= 1
    @duration 2.0 + 8.0 * rand()               # uniform on [2, 10)
    @stop begin
        free[] += 1
        isempty(line) || @schedule immediate serve(dequeue!(line))
    end
end

@activity arrivals(i, n) begin                 # customer i, then the next
    @start free[] > 0 ? (@schedule immediate serve(i)) : enqueue!(line, i)
    @duration -4.0 * log(rand())               # exponential, mean 4
    @stop i < n && @schedule now arrivals(i + 1, n)
end

@simulation begin
    @schedule at 0.0 arrivals(1, 100)
    start_simulation()
end

print_stats(line.n; title = "Queue length")
```

`@schedule immediate` starts the service before anything else due at the same
time could take the teller.

`Queue`, `enqueue!` and `dequeue!` aren't exported, because their names clash
with DataStructures.jl, so the model imports them from EventLoom. They and the
other queues are described in [Internals](../internals.md#Queues). A queue
keeps its length in a variable, `line.n`, for statistics.

## Waiting for a condition

The bank above checks for a free teller in two places. Instead, give the
activity a condition with `@when`. It then waits, from the time it is scheduled
for, until the condition is true:

```@example activities
Random.seed!(42)
free[] = 2
service_stats = ActivityStats("service")

@activity serve_when_free(customer) begin
    @stats service_stats
    @when free[] > 0
    @start free[] -= 1
    @duration 2.0 + 8.0 * rand()
    @stop free[] += 1
end

@activity arrivals_to_wait(i, n) begin
    @start @schedule now serve_when_free(i)
    @duration -4.0 * log(rand())
    @stop i < n && @schedule now arrivals_to_wait(i + 1, n)
end

@simulation begin
    @schedule at 0.0 arrivals_to_wait(1, 100)
    start_simulation()
end

print_stats(service_stats.queue_length; title = "Queue length")
```

The results are the same, but the model needs no queue of its own. The `@stats`
section counts the customers waiting, as [Statistics](#Statistics) explains. The [activity-based bank example](../examples.md) is a
fuller version of this model.

The conditions are checked when everything due at the current time has run, the
activity that has waited longest first. One activity starts at a time, and the
conditions are then checked again, so two services can't take the same teller.

Some things to keep in mind:

- A condition can be checked many times, so it should only look at the model,
  not change it. It can use the activity's arguments, but not variables set in
  `@start`.
- Conditions are checked only at times when something else happens, or, while a
  process [works continuously](continuous.md), at the time a condition becomes
  true. To start an activity at a given time, use `@schedule at`.
- An activity whose condition is true can start before one that has waited
  longer, if that one's condition is false.
- If only waiting activities are left, the run ends, unless a process is
  working continuously. [`waiting_activities`](@ref)`()` returns them.
- With many activities waiting, checking them all takes time.

## Statistics

To keep statistics of an activity, create an [`ActivityStats`](@ref) and name it
in a `@stats` section, before the others. It can also be an argument of the
activity. Like a [resource](resources.md#Statistics), it keeps them in
[variables](statistics.md):

| Variable | Records |
|---|---|
| `queue_length` | the activities waiting for their condition, weighted by time |
| `wait` | one waiting time per activity with a condition |
| `active` | the activities in progress, weighted by time |

For the bank above, `active` is the number of tellers who are busy:

```@example activities
print_stats(service_stats.wait; title = "Wait time")
print_stats(service_stats.active; title = "Tellers busy")
```

An activity that starts at the time it is scheduled for has a wait of 0, and
isn't counted in `queue_length`. One still waiting when the run ends has its wait
so far recorded then. If you continue the run, its full wait replaces that.

All three keep a history, for [`plot_history`](@ref). For long runs, use
`ActivityStats("service"; history = false)`. To leave out a warm-up period, use
[`reset_stats!`](@ref). Create a new `ActivityStats` for each run of a model,
unless you want the statistics of all the runs together.

## Activities, events and processes

An activity is made of two events, its start and its stop, and
[tracing](running.md#Tracing) shows both:

```@example activities
@simulation begin
    current_trace!(true)
    @schedule at 0.0 delay(2.0)
    start_simulation()
end
```

So, like an event, it can't wait for a [resource](resources.md) with
[`request`](@ref), and it can't be interrupted. For that, or for something that
has several steps, use a [process](processes.md).
