# # Select Accept with Process Check
#
# An EventLoom.jl example of checking which process sent a message. It is the
# lock of `Select-Accept-With-State.jl`, except that the lock server remembers
# the process that holds the lock, in `owner`, and only that process can
# release it.
#
# - `lock` is accepted while the lock is free, when `owner` is `nothing`.
# - `unlock` is always accepted, so a process that sends it wrongly gets an
#   answer at once. The body compares `caller`, the process that sent the
#   message, with `owner`, and the value of `@send` is `true` if the lock was
#   released or `false` if it was refused.
#
# Two intruders try to release a lock they don't hold: the first while it is
# free, and the second while another process holds it. Both are refused, so the
# results of the other processes are the same as in `Simple-Send-Accept.jl`.
#
# `@send`, `@accept` and `@select` aren't exported yet, so they're imported by
# name.
#
# | Parameter | Value |
# |---|---|
# | Processes | `n = 10`, set by `run_simulation(10)` at the end |
# | Start times | Uniform on [0.0, 10.0] |
# | Time holding the lock | Uniform on [1.0, 10.0] |
# | Intruders | 2, at times 1.0 and 5.0 |
# | Random seed | `SEED = 42`, so every run gives the same results |

using EventLoom
using EventLoom: @send, @accept, @select

using Distributions: Uniform
using Random

const SEED = 42                # same results every run; change it for others

EventLoom.greet()

@process lock_server() begin
    owner = nothing            # the process that holds the lock
    while true
        @select begin
            @when isnothing(owner) begin
                @accept caller lock()
                owner = caller
            end
            @accept caller unlock() begin
                caller === owner || return false     # refused
                owner = nothing
                true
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

@process intruder(i::Integer) begin
    if @send the_lock unlock()
        println("$(current_time()): Process intruder($i) released the lock")
    else
        println("$(current_time()): Process intruder($i) was refused")
    end
end

function run_simulation(n::Integer)
    Random.seed!(SEED)
    @simulation begin
        # current_trace!(true)
        global the_lock = @schedule now lock_server()
        for i = 1:n
            @schedule at rand(Uniform(0.0, 10.0)) p1(i)
        end
        @schedule at 1.0 intruder(1)
        @schedule at 5.0 intruder(2)
        start_simulation()
    end
end

run_simulation(10)
