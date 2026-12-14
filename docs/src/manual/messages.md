# Messages between processes

[Processes](processes.md) can send each other messages with [`@send`](@ref) and
[`@accept`](@ref).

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
  process would wait forever.

[Select-Accept-Bounded-Buffer.jl](../examples.md) is a longer example.

DataFramesMeta.jl also exports a macro called `@select`. If a model uses both
packages, say which one you mean with `using EventLoom: @select`, and write the
other as `DataFramesMeta.@select`.
