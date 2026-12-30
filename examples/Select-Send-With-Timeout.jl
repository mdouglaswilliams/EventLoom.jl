# # Send with a Timeout
#
# An EventLoom.jl example of a sender that limits how long it waits, with
# `@select`, a `@send` branch and an `@else` branch. It is the lock of
# Simple-Send-Accept.jl, but the processes are impatient. Each `p1` process
# sends `lock()`, and waits for the lock server to accept it only until its
# patience runs out. If it gets the lock by then, it works for a random time and
# sends `unlock()`. If not, its `lock()` message is taken back out of the lock
# server's queue, and it gives up.
#
# A message accepted at the deadline itself still gets the lock. Once the lock
# server has accepted `lock()`, the process has the lock, so `unlock()` is sent
# without a deadline.
#
# | Parameter | Value |
# |---|---|
# | Processes | `n = 10`, set by `run_simulation(10)` at the end |
# | Start times | Uniform on [0.0, 10.0] |
# | Time holding the lock | Uniform on [1.0, 10.0] |
# | Patience | Uniform on [1.0, 10.0] |
# | Random seed | `SEED = 42`, so every run gives the same results |

using EventLoom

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
gave_up = 0

@process p1(i::Integer, patience::Float64) begin
    println("$(current_time()): Process p1($i) started, " *
            "with patience $(round(patience; digits = 2))")
    @select begin
        begin
            @send the_lock lock()
            println("$(current_time()): Process p1($i) acquired lock")
            work(rand(Uniform(1.0, 10.0)))
            println("$(current_time()): Process p1($i) released lock")
            @send the_lock unlock()
        end
        @else in patience begin
            println("$(current_time()): Process p1($i) gave up waiting")
            global gave_up += 1
        end
    end
    println("$(current_time()): Process p1($i) ended")
end

function run_simulation(n::Integer)
    Random.seed!(SEED)
    global gave_up = 0
    @simulation begin
        # current_trace!(true)
        global the_lock = @schedule now lock_server()
        for i = 1:n
            @schedule at rand(Uniform(0.0, 10.0)) p1(i, rand(Uniform(1.0, 10.0)))
        end
        start_simulation()
        println("$(current_time()): $gave_up of $n processes gave up")
    end
end

run_simulation(10)
