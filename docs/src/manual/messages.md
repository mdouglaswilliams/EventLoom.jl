# Messages between processes

[Processes](processes.md) can send each other messages with [`@send`](@ref) and
[`@accept`](@ref). This is based on the rendezvous of the Ada programming
language, described in the Ada Reference Manual, sections
[9.5.2](http://www.ada-auth.org/standards/22rm/html/RM-9-5-2.html) and
[9.7](http://www.ada-auth.org/standards/22rm/html/RM-9-7.html).

The two processes meet: the sender waits until the other process accepts the
message, and a process that reaches `@accept` waits until there is a message to
accept. The body of `@accept` can take simulated time, and its value goes back
to the sender as the value of `@send`. Here a clerk takes 1 time unit to answer
each question:

```@example messages
using EventLoom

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
- The arguments must match the signature in the `@accept`, including any types. If
  they don't, the sender gets an `ArgumentError`, and the other process goes on
  waiting.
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

## Choosing between messages

[`@select`](@ref) accepts one message of several kinds. Each branch
starts with an `@accept`, and `@when` gives the condition for it. This store
has room for 2 items, so it accepts `put` while there is room, and `take` while
it has something to give:

```@example messages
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
- Branches can accept the same name with different arguments, such as `put(x)`
  and `put(x, y)`.
- The rest of the branch runs after the message has been accepted. It is part
  of the process, so `break` leaves the loop here.
- The conditions are checked once, when the process reaches `@select`, and not
  again while it waits, unlike those of an [activity](activities.md). They
  normally depend on the process's own variables, like `items`.
- It is an error if no condition is true and every branch has one, because the
  process would wait forever, unless there is an `@else` branch (see below).

### Not waiting for ever

An `@else` branch, last in `@select`, says how long to wait. If no open branch
has a message by then, the `@else` branch runs instead. Here a help desk
answers questions until it has had none for 5 time units:

```@example messages
@process help_desk() begin
    while true
        @select begin
            @accept caller ask(question) begin
                println(current_time(), ": answers ", question)
            end
            @else in 5.0 begin
                println(current_time(), ": no questions for 5, so it closes")
                break
            end
        end
    end
end

@process asker(desk, question, delay) begin
    work(delay)
    @send desk ask(question)
end

@simulation begin
    desk = help_desk()
    @schedule at 0.0 desk
    @schedule at 0.0 asker(desk, "where?", 1.0)
    @schedule at 0.0 asker(desk, "when?", 4.0)
    start_simulation()
end
```

The time is counted from when the process reaches `@select`, so the desk closes
5 after the last question.

| Branch | Runs if no open branch has a message |
|:-------|:-------------------------------------|
| `@else now` | at once: it takes a message already waiting, but doesn't wait |
| `@else in delta` | after `delta` |
| `@else at time` | at `time`, which can't be earlier than the current time |

- If the process waits, a message sent at the deadline itself is still accepted.
  `@else now`, and a delay of 0, don't wait: a message sent later at the same
  time is too late.
- With an `@else` branch, it isn't an error if no condition is true: the
  process waits until the deadline, and then runs `@else`.
- The deadline is a fixed time. A process taken out of the wait with
  [`interrupt`](@ref) keeps it: resumed before then, it waits for the rest of
  the time, and resumed later, it takes a message that has come meanwhile, or
  else runs `@else` at once.
- Messages that came for closed branches, or for other names, stay in the queue,
  as without `@else`.

### Giving up on a send

A sender can limit its wait too. In an `@select` whose only branch starts with
`@send`, the `@else` branch runs if the message hasn't been accepted by its
deadline, and the message is taken back. Here customers wait for a clerk, each
for as long as their patience lasts:

```@example messages
@process clerk() begin
    while true
        @accept caller serve(name) begin
            work(3.0)
            println(current_time(), ": served ", name)
        end
    end
end

@process customer(clerk, name, patience) begin
    @select begin
        @send clerk serve(name)
        @else in patience begin
            println(current_time(), ": ", name, " gives up")
        end
    end
end

@simulation begin
    c = clerk()
    @schedule at 0.0 c
    @schedule at 0.0 customer(c, "Ann", 2.0)
    @schedule at 1.0 customer(c, "Bob", 1.0)
    @schedule at 1.0 customer(c, "Cy", 5.0)
    start_simulation()
end
```

The clerk is busy with Ann until 3, so Bob gives up at 2. Cy's message is
accepted at 3, before Cy's deadline at 6, so Cy waits for the answer, though
it comes only at 6.

- The branch can start with `x = @send ...`, to use the response in the rest of
  the branch. A `@send` by itself gives the response as the value of `@select`.
- A message accepted at the deadline itself is answered.
- Once its message is accepted, the sender waits for the response, however long
  the `@accept` body takes.
- With `@else now`, the message must be accepted at the current time. The callee
  is waiting in an `@accept` for it, or reaches one before the clock moves.
- It is still an error if the callee ends before it accepts the message.
- The `@send` branch must be the only one apart from `@else`, without `@when`.

## Processes that wait for each other

A sender waits until its message is answered, and accepts nothing meanwhile. So
two processes that send to each other at the same time both wait for ever. The
run doesn't fail: it ends when nothing else is left, with both of them
`delayed` in [`waiting_processes`](@ref) (see
[Processes that are stuck](processes.md#Processes-that-are-stuck)):

```@example messages
@process partner(name, other) begin
    @send other[] hello()
    println(name, " got an answer")     # never reached
end

@simulation begin
    left, right = Ref{Any}(), Ref{Any}()
    left[] = partner("left", right)
    right[] = partner("right", left)
    @schedule at 0.0 left[]
    @schedule at 0.0 right[]
    start_simulation()
    println([p.state for p in waiting_processes()])
end
```

The same happens to a process that sends to `caller` in the body of the
`@accept` that is answering it, because `caller` is waiting for that answer. To
avoid both:

- Give the answer as the value of the `@accept` body, rather than as a message.
- If the body decides on messages to send, note them, and send them after the
  `@accept`. The harbor master in
  [Harbor-Model-Messages.jl](../examples.md) does this.
- Let one side do the sending, and the other accept, or limit the wait with
  `@else` (see [Giving up on a send](#Giving-up-on-a-send)).

## Longer examples

[Select-Accept-Bounded-Buffer.jl](../examples.md) is a longer example of
`@select`, and [Select-Send-With-Timeout.jl](../examples.md) of a send with a
deadline.

DataFramesMeta.jl also exports a macro called `@select`. If a model uses both
packages, say which one you mean with `using EventLoom: @select`, and write the
other as `DataFramesMeta.@select`.
