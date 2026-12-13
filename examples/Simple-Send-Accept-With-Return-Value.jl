# # Simple Send and Accept with Return Value
#
# An EventLoom.jl example of messages that return a value. It is the lock of
# `Simple-Send-Accept.jl`, except that a process sends its number with
# `lock(i)`, and gets back a string saying that it has the lock.
#
# The lock server accepts `lock` and `unlock` messages in turn, so only one
# process holds the lock at a time. The others wait, and get the lock in the
# order they asked for it.
#
# The value of the body of `@accept` is sent back, and becomes the value of
# `@send`. A `return` in the body ends only the body, not the lock server,
# which goes on to accept `unlock`.
#
# `@send` and `@accept` aren't exported yet, so they're imported by name.
#
# | Parameter | Value |
# |---|---|
# | Processes | `n = 10`, set by `run_simulation(10)` at the end |
# | Start times | Uniform on [0.0, 10.0] |
# | Time holding the lock | Uniform on [1.0, 10.0] |
# | Random seed | `SEED = 42`, so every run gives the same results |

using EventLoom
using EventLoom: @send, @accept

using Distributions: Uniform
using Random

const SEED = 42                # same results every run; change it for others

EventLoom.greet()

@process lock_server() begin
    while true
        @accept caller lock(i::Integer) begin
            return "lock granted to p1($i)"
        end
        @accept caller unlock()
    end
end

the_lock = nothing

@process p1(i::Integer) begin
    println("$(current_time()): Process p1($i) started")
    let msg = @send the_lock lock(i)
        println("$(current_time()): Process p1($i) received \"$msg\"")
    end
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
