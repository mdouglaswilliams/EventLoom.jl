# Benchmark of a whole model: the two-teller bank of
# examples/Process-Based-Bank-Model.jl, timed in two ways.
#
# Run it from the repository's root folder:
#
#     julia --project=. benchmark/bank_model.jl [repetitions]
#
# - One long run: 1,000,000 customers in one simulation.
# - Many short runs: 10,000 simulations of 100 customers each, nested in an
#   outer simulation that records each run's result.
#
# These are the bank-model benchmarks of the Racket Simulation Collection
# (bench-process-based-bank-model.rkt and bench-open-loop-bank-model.rkt), so
# the two can be timed on the same machine. The random draws are written out,
# as random-exponential and random-flat are in Racket, so the model needs no
# other packages.
#
# Each benchmark runs once to compile, then `repetitions` more times (10 by
# default). The check is the mean number of busy tellers, which should be close
# to 1.5: a 6-minute mean service time, with a customer every 4 minutes. Times
# are in seconds; compare runs on the same machine only.

using EventLoom
using Random

const N_TELLERS = 2
const MEAN_INTERARRIVAL_TIME = 4.0
const MIN_SERVICE_TIME = 2.0
const MAX_SERVICE_TIME = 10.0

tellers = nothing

random_exponential(mean) = -mean * log(rand())
random_flat(a, b) = a + (b - a) * rand()

@process generator(n::Integer) begin
    for i = 1:n
        @schedule now customer(i)
        if i < n
            work(random_exponential(MEAN_INTERARRIVAL_TIME))
        end
    end
end

@process customer(i::Integer) begin
    @with_resource tellers begin
        work(random_flat(MIN_SERVICE_TIME, MAX_SERVICE_TIME))
    end
end

"One run of `n` customers. Returns the mean number of busy tellers."
function one_long_run(n)
    @simulation begin
        global tellers = Resource(N_TELLERS, "tellers")
        @schedule at 0.0 generator(n)
        start_simulation()
        EventLoom.mean(tellers.allocated.stats)
    end
end

"""
`n1` runs of `n2` customers, each in its own simulation inside an outer one.
Returns the average, over the runs, of the mean number of busy tellers.
"""
function many_short_runs(n1, n2)
    total = 0.0
    @simulation begin
        result = Variable{Float64}()
        for _ in 1:n1
            m = @simulation begin
                global tellers = Resource(N_TELLERS, "tellers")
                @schedule at 0.0 generator(n2)
                start_simulation()
                EventLoom.mean(tellers.allocated.stats)
            end
            total += m
            result[] = m
        end
    end
    return total / n1
end

median(xs) = (s = sort(xs); n = length(s);
              isodd(n) ? s[(n + 1) ÷ 2] : (s[n ÷ 2] + s[n ÷ 2 + 1]) / 2)

"Run `f` once, then `reps` more times, and print the times and the check."
function report(name, f, reps)
    GC.gc()
    first = @timed f()
    times = Float64[]
    gctimes = Float64[]
    checks = Float64[]
    for _ in 1:reps
        GC.gc()
        t = @timed f()
        push!(times, t.time)
        push!(gctimes, t.gctime)
        push!(checks, t.value)
    end
    r(x) = round(x, digits=2)
    println(rpad(name, 18), rpad(r(first.time), 12), rpad(r(median(times)), 10),
            rpad("$(r(minimum(times)))–$(r(maximum(times)))", 14),
            rpad(r(median(gctimes)), 10),
            round(minimum(checks), digits=3), "–", round(maximum(checks), digits=3))
end

function main(reps)
    Random.seed!(42)
    println("Two-teller bank model, $reps repetitions after a first run")
    println(rpad("", 18), rpad("first (s)", 12), rpad("median", 10),
            rpad("range", 14), rpad("GC", 10), "busy tellers")
    report("one long run", () -> one_long_run(1_000_000), reps)
    report("many short runs", () -> many_short_runs(10_000, 100), reps)
end

main(isempty(ARGS) ? 10 : parse(Int, ARGS[1]))
