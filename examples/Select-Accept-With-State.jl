# # Select Accept with State
#
# An EventLoom.jl example of choosing which message to accept with `@select`.
# It is the lock of `Simple-Send-Accept.jl`, except that the lock server keeps
# track of whether the lock is held, in `locked`, instead of accepting `lock`
# and `unlock` in turn.
#
# `@when` gives the condition for accepting a message: `lock` while nobody holds
# the lock, and `unlock` while somebody does. A process that sends `lock` while
# another holds the lock waits until the lock server accepts it. The rest of
# each branch runs after its message has been accepted.
#
# Only one message can be accepted at a time here, so the results are the same
# as those of `Simple-Send-Accept.jl`. See `Select-Accept-Bounded-Buffer.jl`
# for a process that can often accept either of two.
#
# `@send`, `@accept` and `@select` aren't exported yet, so they're imported by
# name.
#
# | Parameter | Value |
# |---|---|
# | Processes | `n = 10`, set by `run_simulation(10)` at the end |
# | Start times | Uniform on [0.0, 10.0] |
# | Time holding the lock | Uniform on [1.0, 10.0] |
# | Random seed | `SEED = 42`, so every run gives the same results |

using EventLoom
using EventLoom: @send, @accept, @select

using Distributions: Uniform
using Random

const SEED = 42                # same results every run; change it for others

EventLoom.greet()

@process lock_server() begin
    locked = false
    while true
        @select begin
            @when !locked begin
                @accept caller lock()
                locked = true
            end
            @when locked begin
                @accept caller unlock()
                locked = false
            end
        end
    end
end

the_lock = nothing

@process p1(i::Integer) begin
    println("$(current_time()): Process p1($i) started")
    @send the_lock lock()
    println("$(current_time()): Process p1($i) acquired lock")
    work(rand(Uniform(1.0, 10.0)))
    println("$(current_time()): Process p1($i) released lock")
    @send the_lock unlock()
    println("$(current_time()): Process p1($i) ended")
end

function run_simulation(n::Integer)
    Random.seed!(SEED)
    @simulation begin
        # current_trace!(true)
        global the_lock = @schedule now lock_server()
        for i = 1:n
            @schedule at rand(Uniform(0.0, 10.0)) p1(i)
        end
        start_simulation()
    end
end

run_simulation(10)
