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
two. Each activity has its own.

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
time could take the teller. The
[activity-based bank example](../examples.md) is a fuller version of this model.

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
[`request`](@ref), and it can't be interrupted. It also starts only when it is
scheduled, not by itself when a condition is met. For something that waits, or
that has several steps, use a [process](processes.md).
