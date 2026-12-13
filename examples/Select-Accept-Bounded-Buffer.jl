# # Bounded Buffer with Select
#
# An EventLoom.jl example of choosing which message to accept with `@select`. A
# producer makes items and puts them in a buffer, and a consumer takes them out
# and uses them. The buffer has limited space, so the producer waits when it is
# full, and the consumer waits when it is empty.
#
# The buffer is a process that accepts three messages:
#
# - `put(item)`, while there is room;
# - `take()`, while there is something to take. The item is the value of `@send`
#   in the consumer;
# - `close()`, always. It ends the loop, and so the process.
#
# When the buffer is neither full nor empty, it accepts `put` or `take`,
# whichever is sent first. The variable `held` records the number of items in
# the buffer.
#
# When the buffer is full, taking an item lets in the one the producer is
# waiting to put. Both happen at the same time, and the producer then continues
# first, so its line is printed above the consumer's.
#
# `@send`, `@accept` and `@select` aren't exported yet, so they're imported by
# name.
#
# | Parameter | Value |
# |---|---|
# | Items | `n = 10`, set by `run_simulation(10)` at the end |
# | Space in the buffer | `CAPACITY = 2` items |
# | Time to make an item | Uniform on [0.0, 4.0] |
# | Time to use an item | Uniform on [0.0, 5.0] |
# | Random seed | `SEED = 42`, so every run gives the same results |

using EventLoom
using EventLoom: @send, @accept, @select

using Distributions: Uniform
using Random

const SEED = 42                # same results every run; change it for others
const CAPACITY = 2

EventLoom.greet()

@process bounded_buffer(capacity::Integer, held) begin
    items = Int[]
    while true
        @select begin
            @when length(items) < capacity begin
                @accept caller put(item) begin
                    push!(items, item)
                    held[] = length(items)
                end
            end
            @when !isempty(items) begin
                @accept caller take() begin
                    held[] -= 1
                    popfirst!(items)
                end
            end
            begin
                @accept caller close()
                break
            end
        end
    end
    println("$(current_time()): Buffer closed")
end

@process producer(n::Integer, buffer) begin
    for item = 1:n
        work(rand(Uniform(0.0, 4.0)))
        println("$(current_time()): Producer made item $item")
        @send buffer put(item)
        println("$(current_time()): Producer put item $item in the buffer")
    end
end

@process consumer(n::Integer, buffer) begin
    for _ = 1:n
        println("$(current_time()): Consumer is ready")
        item = @send buffer take()
        println("$(current_time()): Consumer took item $item")
        work(rand(Uniform(0.0, 5.0)))
    end
    @send buffer close()
end

function run_simulation(n::Integer)
    Random.seed!(SEED)
    @simulation begin
        # current_trace!(true)
        held = Var(0)
        buffer = @schedule now bounded_buffer(CAPACITY, held)
        @schedule now producer(n, buffer)
        @schedule now consumer(n, buffer)
        start_simulation()
        print_stats(held, title="Items in the Buffer")
    end
end

run_simulation(10)
