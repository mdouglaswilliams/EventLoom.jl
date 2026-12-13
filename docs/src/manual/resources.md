# Resources

A [`Resource`](@ref) has a fixed number of units, such as tellers in a bank,
that processes take, one or more at a time. If there aren't enough free, a
process waits in the resource's queue. Waiting processes are served in the order
they asked, unless you give them [priorities](#Priorities).

## Using a resource

[`@with_resource`](@ref) takes a unit, waiting if necessary, runs its body, and
gives the unit back, even if the body throws:

```@example resources
using EventLoom

@process customer(name, tellers) begin
    println(current_time(), ": ", name, " arrives")
    @with_resource tellers begin
        println(current_time(), ": ", name, " is served")
        work(2.0)
    end
    println(current_time(), ": ", name, " leaves")
end

tellers = Resource(1, "teller")

@simulation begin
    @schedule at 0.0 customer("Ann", tellers)
    @schedule at 0.5 customer("Bob", tellers)
    start_simulation()
end
```

[`request`](@ref) and [`release`](@ref) are the two halves of
`@with_resource`, for when a unit is taken in one place and given back in
another. `release` can also be called from an event.

`Resource("name")`, without a number of units, is unlimited: it never makes a
process wait, and only counts the units in use.

## Several units at once

A process can take several units together, such as a ship that needs two cranes.
Give the number after the resource. The process waits until it can have all of
them:

```@example resources
@process ship(name, n, cranes) begin
    @with_resource cranes n begin
        println(current_time(), ": ", name, " starts with ", n)
        work(4.0)
    end
    println(current_time(), ": ", name, " is done")
end

cranes = Resource(3, "cranes")

@simulation begin
    @schedule at 0.0 ship("Aurora", 2, cranes)
    @schedule at 1.0 ship("Borealis", 2, cranes)
    @schedule at 2.0 ship("Comet", 1, cranes)
    start_simulation()
end
```

One crane is free when the Comet arrives, but it doesn't overtake the Borealis,
which asked first. Otherwise, a steady stream of small ships could keep a big
one waiting for ever.

With the two halves, it is `request(cranes, 2)` and `release(cranes, 2)`. The
units can also be given back a few at a time. Asking for more units than the
resource has throws an `ArgumentError`.

## Priorities

Give a `priority` to serve some processes before others. The highest is served
first, and equal ones in the order they asked. It is 0 if you don't give one:

```@example resources
@process patient(name, p, doctors) begin
    @with_resource doctors priority=p begin
        println(current_time(), ": ", name, " is seen")
        work(5.0)
    end
end

doctors = Resource(1, "doctors")

@simulation begin
    @schedule at 0.0 patient("Ann", 0, doctors)
    @schedule at 1.0 patient("Bob", 0, doctors)
    @schedule at 2.0 patient("Cy, an emergency,", 1, doctors)
    start_simulation()
end
```

Cy goes ahead of Bob, but doesn't take the doctor away from Ann: a process keeps
its units until it releases them. To use both, write
`@with_resource doctors 2 priority=1 begin ... end`, or
`request(doctors, 2; priority = 1)`.

## Statistics

Each resource keeps statistics in four [variables](statistics.md):

| Variable | Records |
|---|---|
| `available` | the units free, weighted by time |
| `allocated` | the units in use, weighted by time, with a history |
| `queue_length` | the processes waiting, weighted by time, with a history |
| `wait` | one waiting time per request, with a history |

A wait is recorded when the process gets its units. A process still in the
queue when [`start_simulation`](@ref) returns, for example when the run is
stopped at a time limit, has the time it has waited so far recorded then, so
the longest waits aren't left out. If you call `start_simulation` again to
continue the run, its full wait replaces that.

The histories keep every change of value, for [`plot_history`](@ref), so they
grow for as long as the simulation runs. For long runs that don't need plots,
create the resource with `history = false`, for example
`Resource(2, "tellers"; history = false)`, to keep the statistics only.

Create a new resource for each run of a model, unless you want the statistics
of all the runs together. If a run stops before every process has finished, a
resource it used may still have units in use and processes in its queue.

Here is a bank with two tellers and 100 customers. Service takes between 2 and
10 time units, and customers arrive on average every 4:

```@example resources
using Random
Random.seed!(42)

@process bank_customer(tellers) begin
    @with_resource tellers begin
        work(2.0 + 8.0 * rand())           # uniform on [2, 10)
    end
end

@process arrivals(n, tellers) begin
    for i in 1:n
        @schedule now bank_customer(tellers)
        i < n && work(-4.0 * log(rand()))  # exponential, mean 4
    end
end

bank = Resource(2, "tellers")
@simulation begin
    @schedule at 0.0 arrivals(100, bank)
    start_simulation()
end

print_stats(bank.wait; title = "Wait time")
print_stats(bank.queue_length; title = "Queue length")
```

The [bank examples](../examples.md) build the same model in three ways, with
Distributions.jl for the random times. Two more run it thousands of times, as
[Many runs](running.md#Many-runs) explains.
