# # Simple Send and Accept with Arguments
#
# An EventLoom.jl example of messages with arguments. It is the lock of
# `Simple-Send-Accept.jl`, except that a process sends its name with
# `my_lock(name)`, and the lock process prints who gets the lock.
#
# The lock process accepts `my_lock` and `my_unlock` messages in turn, so only
# one process holds the lock at a time. The others wait, and get the lock in
# the order they asked for it.
#
# `@accept` sets `name` to the value sent, for use in its body. The sender
# waits until the body has finished.
#
# Messages are matched by name only. The type in `name::AbstractString` is a
# check: sending something else, as in `my_lock(3)`, is an error that stops the
# simulation.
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

@process lock_process() begin
    while true
        @accept caller my_lock(name::AbstractString) begin
            println("$(current_time()): Lock granted to $name")
        end
        @accept caller my_unlock()
    end
end

the_lock = nothing

@process p1(i::Integer) begin
    println("$(current_time()): Process p1($i) started")
    @send the_lock my_lock("p1($i)")
    println("$(current_time()): Process p1($i) acquired lock")
    work(rand(Uniform(1.0, 10.0)))
    println("$(current_time()): Process p1($i) released lock")
    @send the_lock my_unlock()
    println("$(current_time()): Process p1($i) ended")
end

function run_simulation(n::Integer)
    Random.seed!(SEED)
    @simulation begin
        # current_trace!(true)
        global the_lock = @schedule now lock_process()
        for i = 1:n
            @schedule at rand(Uniform(0.0, 10.0)) p1(i)
        end
        start_simulation()
    end
end

run_simulation(10)
