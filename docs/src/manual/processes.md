# Processes

## Defining a process

A process runs over simulated time. Define one with [`@process`](@ref), which,
like [`@event`](@ref), defines a function. Calling it creates a
[`Process`](@ref), and [`@schedule`](@ref) starts it. In the body,
[`work`](@ref)`(dt)` lets `dt` time units pass before the next line runs, while
other events and processes carry on. [`hold`](@ref)`(dt)` does the same, and
reads better when the process is waiting rather than working, such as a
customer browsing. Here two jobs work at the same time:

```@example processes
using EventLoom

@process job(name, d) begin
    println(current_time(), ": ", name, " starts")
    work(d)
    println(current_time(), ": ", name, " finishes")
end

@simulation begin
    @schedule at 0.0 job("A", 3.0)
    @schedule at 1.0 job("B", 1.0)
    start_simulation()
end
```

A process can schedule events and other processes, and loop for as long as it
likes. This one creates a customer every 2 time units:

```@example processes
@process customer(i) begin
    println(current_time(), ": customer ", i, " arrives")
end

@process generator(n) begin
    for i in 1:n
        @schedule now customer(i)
        work(2.0)
    end
end

@simulation begin
    @schedule at 0.0 generator(3)
    start_simulation()
end
```

## Statistics

To record how many processes are in the system and how long each one stays,
create a [`ProcessStats`](@ref) and name it in `@stats`, as the first line of the
process. It can also be an argument of the process:

```@example processes
@process visitor(tellers, visits) begin
    @stats visits
    @with_resource tellers begin
        work(5.0)
    end
end

tellers = Resource(1, "teller")
visits = ProcessStats("visitors")

@simulation begin
    @schedule at 0.0 visitor(tellers, visits)
    @schedule at 1.0 visitor(tellers, visits)
    start_simulation()
end

print_stats(visits.in_system; title = "Visitors in the bank")
print_stats(visits.time_in_system; title = "Length of visit")
```

| Variable | Records |
|---|---|
| `in_system` | the processes that have started and not finished, weighted by time |
| `time_in_system` | one time per process, from its start to its finish |

The time in the system includes waiting. The second visitor waits 4 time units
for the teller, and so stays for 9. The wait alone is in the resource's own
[statistics](resources.md#Statistics).

A process counts until its body ends for any reason. It still counts while it is
interrupted or suspended, so to make a customer leave, [cancel](#Cancelling) the
process. One still in the system when the run ends has its time so
far recorded then, and if you continue the run, its full time replaces that.

Both variables keep a history, for [`plot_history`](@ref). For long runs, use
`ProcessStats("visitors"; history = false)`. To leave out a warm-up period, use
[`reset_stats!`](@ref). Create a new `ProcessStats` for each run of a model,
unless you want the statistics of all the runs together.

## Process states

A process is always in one of these states, which [tracing](running.md#Tracing)
shows as they change:

| State | Meaning |
|---|---|
| `:created` | created, not yet started |
| `:active` | running |
| `:working` | in [`work`](@ref), or resumed and on the clock again |
| `:delayed` | waiting for a [resource](resources.md), or for a [message](#Messages-between-processes) it sent to be accepted |
| `:accepting` | waiting for a [message](#Messages-between-processes) to accept |
| `:interrupted` | taken off the clock by [`interrupt`](@ref) |
| `:suspended` | stopped itself with [`suspend`](@ref) |
| `:terminated` | finished |

## Interrupting and resuming

Another event or process can take a working process off the clock:

- `notice = interrupt(p)` stops `p` and returns a notice whose `time` is the
  time `p` still had left to work.
- `resume(p, notice)` puts `p` back on the clock, to finish `notice.time` from
  now. You can change `notice.time` first, for example when the process speeds
  up or slows down.

```@example processes
@process long_job() begin
    work(10.0)
    println(current_time(), ": done")
end

@event pause(p) begin
    notice = interrupt(p)
    println(current_time(), ": paused with ", notice.time, " left")
    @schedule in 3.0 restart(p, notice)
end

@event restart(p, notice) begin
    println(current_time(), ": restarted")
    resume(p, notice)
end

@simulation begin
    p = long_job()
    @schedule at 0.0 p
    @schedule at 4.0 pause(p)
    start_simulation()
end
```

The [harbor example](../examples.md) uses this to model ships sharing cranes:
a second ship arriving doubles the time the first has left.

A process waiting for a [resource](resources.md) can be interrupted too. It is
taken out of the resource's queue, and the notice's `time` is 0. Resumed, it
asks for the resource again, behind the others with its priority. To take a
process out of the queue for good, [cancel](#Cancelling) it.

So can a process waiting to accept a [message](#Messages-between-processes).
Again the notice's `time` is 0, and once resumed the process goes back to
waiting. Interrupting a process that isn't waiting for any of these, such as
one that has suspended itself or finished, throws an `ArgumentError`.

## Cancelling

[`cancel`](@ref)`(p)` ends a process. Here the bank closes at 3, and the customers
who are still waiting for the teller leave:

```@example processes
@process late_customer(name, teller) begin
    @with_resource teller begin
        println(current_time(), ": ", name, " is served")
        work(4.0)
    end
    println(current_time(), ": ", name, " leaves")
end

@event close(customers) begin
    println(current_time(), ": the bank closes")
    for p in customers
        p.state === :delayed && cancel(p)      # only if still waiting
    end
end

@simulation begin
    teller = Resource(1, "teller")
    customers = [late_customer(name, teller) for name in ("Ann", "Bob", "Cat")]
    for (i, p) in enumerate(customers)
        @schedule at i - 1.0 p
    end
    @schedule at 3.0 close(customers)
    start_simulation()
end
```

Without the check of her state, Ann would be cancelled while being served. For
customers who give up after some time, a `patience` is simpler (see
[Giving up](resources.md#Giving-up)).

A process can be cancelled whatever it is waiting for, and before it starts. It
ends at the current time, as if an error was thrown where it is waiting, but the
simulation carries on. So `finally` blocks run, and `@with_resource` gives back
its units. `cancel` returns `false` if the process has already ended. A process
can also cancel itself.

Some things to keep in mind:

- The wait of a process cancelled in a resource's queue is in the resource's
  `abandoned` statistics, not in `wait`.
- If you take units with `request`, give them back in a `finally` block.
- A `catch` that catches every exception also catches the cancellation, and the
  process carries on.
- A process that sent a [message](#Messages-between-processes) to the cancelled
  one, and has had no answer, gets an `ArgumentError`.

## Suspending

[`suspend`](@ref) stops a process until something else schedules it again, for
example with `@schedule now p`:

```@example processes
@process waiter() begin
    println(current_time(), ": waiting")
    suspend()
    println(current_time(), ": woken")
end

@event wake(p) begin
    @schedule now p
end

@simulation begin
    p = waiter()
    @schedule at 0.0 p
    @schedule at 5.0 wake(p)
    start_simulation()
end
```

Only a process that isn't waiting for something else can be woken this way.
Scheduling a process that is working, has finished, or is waiting for a
[resource](resources.md) or a [message](#Messages-between-processes) throws an
`ArgumentError`.

## Messages between processes

Processes can send each other messages with [`@send`](@ref) and
[`@accept`](@ref).

The two processes meet: the sender waits until the other process accepts the
message, and a process that reaches `@accept` waits until there is a message to
accept. The body of `@accept` can take simulated time, and its value goes back
to the sender as the value of `@send`. Here a clerk takes 1 time unit to answer
each question:

```@example processes
@process clerk(n) begin
    for _ in 1:n
        @accept caller price(item, quantity) begin
            work(1.0)
            quantity * length(item)
        end
    end
end

@process buyer(item, quantity, seller) begin
    println(current_time(), ": asks about ", item)
    cost = @send seller price(item, quantity)
    println(current_time(), ": ", item, " costs ", cost)
end

@simulation begin
    seller = clerk(2)
    @schedule at 0.0 seller
    @schedule at 1.0 buyer("tea", 2, seller)
    @schedule at 1.5 buyer("coffee", 1, seller)
    start_simulation()
end
```

- `caller` is set to the process that sent the message.
- `return x` in the body ends only the body, and sends `x` back. The process
  goes on after the `@accept`. Elsewhere in a process, `return` ends the
  process.
- Without a body, as in `@accept caller ping()`, the sender continues as soon
  as its message is accepted, and gets `nothing` back.
- Messages with the same name are accepted in the order they were sent.
  Messages with other names stay in the queue for a later `@accept`.
- Sending doesn't disturb a process that is working, holding or suspended. The
  message waits until that process reaches an `@accept` for it.
- Sending to a process that has terminated, or to the sender itself, throws an
  `ArgumentError`. So does a message that never gets its answer, because the
  other process ends first or an error ends the body of the `@accept`. The
  sender can catch it and carry on.

[Simple-Send-Accept.jl](../examples.md) uses messages to share a lock between
ten processes.

### Choosing between messages

[`@select`](@ref) accepts one message of several kinds. Each branch
starts with an `@accept`, and `@when` gives the condition for it. This store
has room for 2 items, so it accepts `put` while there is room, and `take` while
it has something to give:

```@example processes
@process store(capacity) begin
    items = []
    while true
        @select begin
            @when length(items) < capacity begin
                @accept caller put(item) begin
                    push!(items, item)
                end
            end
            @when !isempty(items) begin
                @accept caller take() begin
                    popfirst!(items)
                end
            end
            begin
                @accept caller close()
                break
            end
        end
    end
    println(current_time(), ": the store closes")
end

@process maker(shop) begin
    for item in ("cup", "plate", "bowl")
        @send shop put(item)
        println(current_time(), ": put the ", item)
    end
end

@process taker(shop) begin
    for _ in 1:3
        work(1.0)
        println(current_time(), ": took the ", @send shop take())
    end
    @send shop close()
end

@simulation begin
    shop = store(2)
    @schedule at 0.0 shop
    @schedule at 0.0 maker(shop)
    @schedule at 0.0 taker(shop)
    start_simulation()
end
```

The bowl has to wait until the cup has been taken. Both happen at 1.0: the store
accepts `take` and then `put` without a pause, and the sender it accepted last
continues first.

- A branch without `@when`, such as the one for `close`, is always open. It
  needs the `begin ... end` around it only if more lines follow the `@accept`.
- The process takes the message that was sent first of those an open branch
  accepts, and waits if there is none. The others stay in the queue.
- The rest of the branch runs after the message has been accepted. It is part
  of the process, so `break` leaves the loop here.
- The conditions are checked once, when the process reaches `@select`, and not
  again while it waits, unlike those of an [activity](activities.md). They
  normally depend on the process's own variables, like `items`.
- It is an error if no condition is true and every branch has one, because the
  process would wait forever.

[Select-Accept-Bounded-Buffer.jl](../examples.md) is a longer example.

DataFramesMeta.jl also exports a macro called `@select`. If a model uses both
packages, say which one you mean with `using EventLoom: @select`, and write the
other as `DataFramesMeta.@select`.

## Processes that are stuck

A run ends when nothing is left that can happen, even if some processes are
still waiting. [`EventLoom.waiting_processes`](@ref)`()` lists the processes that
have started and not ended. Here each process has the unit the other one needs:

```@example processes
@process greedy(first, second) begin
    @with_resource first begin
        work(1.0)
        @with_resource second begin
            work(1.0)
        end
    end
end

@simulation begin
    pen, paper = Resource(1, "pen"), Resource(1, "paper")
    @schedule at 0.0 greedy(pen, paper)
    @schedule at 0.0 greedy(paper, pen)
    start_simulation()
    for p in EventLoom.waiting_processes()
        println(current_time(), ": ", p)
    end
end
```

The state in brackets shows what each one is doing:

| State | The process is |
|---|---|
| `delayed` | waiting for a resource, or for the answer to a message |
| `accepting` | waiting for a message |
| `suspended` | waiting to be scheduled |
| `interrupted` | waiting to be resumed |
| `working` | on the clock, if the run was stopped or had an `until`, or it called `hold(Inf)` |

A process in the list isn't always a mistake. One that serves others, like the
store [above](#Choosing-between-messages) if nobody closes it, is left waiting
for its next message.

## Errors in a process

If an error escapes a process, the process ends and the simulation stops.
[`start_simulation`](@ref) throws a [`EventLoom.ProcessError`](@ref EventLoom.ProcessError)
that names the process and the time, and wraps the original error and its
backtrace:

```@example processes
@process faulty() begin
    work(2.0)
    error("out of stock")
end

try
    @simulation begin
        @schedule at 0.0 faulty()
        start_simulation()
    end
catch err
    e = err.task.exception      # @simulation wraps it in a TaskFailedException
    println(typeof(e), ": ", e.process.name, " failed at ", e.time)
    println("  ", e.exception)
end
nothing # hide
```

Its `process`, `time` and `exception` fields are the process, the time and
the original error; printed in full, it shows the original backtrace too. To
let a model carry on after an error, catch it inside the process.
