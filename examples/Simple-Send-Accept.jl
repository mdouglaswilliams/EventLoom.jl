# # Simple Send and Accept
#
# An EventLoom.jl example of message passing between processes. A lock server
# process accepts `lock()` and `unlock()` messages in turn, so only one process
# holds the lock at a time. Ten `p1` processes start at random times, send
# `lock()`, work for a random time, and send `unlock()`. A process that sends
# `lock()` while another holds the lock waits until the lock server accepts it.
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
        @accept caller lock()
        @accept caller unlock()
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
