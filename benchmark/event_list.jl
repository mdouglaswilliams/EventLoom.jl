# Benchmark of EventLoom's run loop: the time per event, and per process step,
# with different numbers of events pending on the future event list.
#
# Run it from the repository's root folder:
#
#     julia --project=. benchmark/event_list.jl
#
# Each run does 200,000 events or process steps. With k pending, k events (or
# processes) each reschedule themselves after a random delay, so the future
# event list stays at about k notices. With many processes, each does only a
# few steps, so creating and starting them is part of the time per step. Times
# are in nanoseconds; compare runs on the same machine only.

using EventLoom
using Random

const LEFT = Ref(0)

@event tick() begin
    LEFT[] -= 1
    LEFT[] > 0 && @schedule in rand() tick()
end

@event arrive(name, n::Int) begin nothing end

@process looper(n) begin
    for _ in 1:n
        work(rand())
    end
end

function run_events(k, total)
    LEFT[] = total
    @simulation begin
        for _ in 1:k
            @schedule at rand() tick()
        end
        start_simulation()
    end
end

function run_processes(k, total)
    @simulation begin
        for _ in 1:k
            @schedule at rand() looper(total ÷ k)
        end
        start_simulation()
    end
end

const SINK = Ref{Any}(nothing)    # keeps results, so the calls aren't optimized away

"Average nanoseconds per call of `f`, over `n` calls."
function per_call(f, n)
    start = time_ns()
    for _ in 1:n
        SINK[] = f()
    end
    return (time_ns() - start) / n
end

function main(; total = 200_000)
    Random.seed!(1)
    run_events(10, 1_000)                      # compile first
    run_processes(10, 1_000)
    make_tick() = tick()
    make_arrive() = arrive("Bob", 3)
    make_tick(); make_arrive()

    println("Creating an event")
    println("  tick():          ", round(Int, per_call(make_tick, 10^6)), " ns, ",
            @allocated(SINK[] = make_tick()), " bytes")
    println("  arrive(Bob, 3):  ", round(Int, per_call(make_arrive, 10^6)), " ns, ",
            @allocated(SINK[] = make_arrive()), " bytes")
    println()
    println(rpad("Pending", 10), rpad("ns per event", 16), "ns per process step")
    for k in (10, 100, 1_000, 10_000, 100_000)
        events = @elapsed run_events(k, total)
        processes = @elapsed run_processes(k, total)
        println(rpad(k, 10), rpad(round(Int, 1e9 * events / total), 16),
                round(Int, 1e9 * processes / total))
    end
end

main()
