# Tests of continuous simulation, included by runtests.jl; this file also runs alone.
using EventLoom, Test
using EventLoom: RKF45, rkf45_step!, next_step, hermite!

@testset "Integrator" begin
    decay!(d, t, y) = (d[1] = -y[1])
    oscillator!(d, t, y) = (d[1] = y[2]; d[2] = -y[1])

    # Integrate from (0, y0) to tend, choosing the step size adaptively
    function integrate(f!, y0, tend)
        w = RKF45(length(y0))
        t, y, h = 0.0, copy(y0), 0.1
        while t < tend
            last = h >= tend - t
            step = last ? tend - t : h
            ratio = rkf45_step!(f!, w, t, y, step)
            if ratio <= 1
                t = last ? tend : t + step
                copyto!(y, w.ynew)
            end
            h = next_step(step, ratio)
        end
        return y
    end

    @testset "one step of exponential decay is accurate" begin
        w = RKF45(1)
        ratio = rkf45_step!(decay!, w, 0.0, [1.0], 0.1)
        @test w.ynew[1] ≈ exp(-0.1) atol = 1e-9
        @test w.f0 == [-1.0]
        @test 0 <= ratio < 1
    end

    @testset "the error ratio is scaled by the tolerances" begin
        w = RKF45(1)
        coarse = rkf45_step!(decay!, w, 0.0, [2.0], 0.5)
        w.abstol = 1e-3
        @test rkf45_step!(decay!, w, 0.0, [2.0], 0.5) ≈ coarse * 1e-3
        w.abstol, w.reltol = 0.0, 1e-3
        @test rkf45_step!(decay!, w, 0.0, [2.0], 0.5) ≈ coarse * 1e-6 / 2e-3
    end

    @testset "stages are evaluated at the right times" begin
        # y' = 5t^4 is integrated exactly by the fifth-order solution
        w = RKF45(1)
        rkf45_step!((d, t, y) -> (d[1] = 5t^4), w, 1.0, [1.0], 2.0)
        @test w.ynew[1] ≈ 3.0^5
    end

    @testset "a component with no change has no error at zero tolerance" begin
        w = RKF45(1)
        w.abstol = 0.0
        @test rkf45_step!((d, t, y) -> (d[1] = 0.0), w, 0.0, [0.0], 1.0) == 0.0
    end

    @testset "a step that is not a number is never accepted" begin
        w = RKF45(2)
        ratio = rkf45_step!((d, t, y) -> (d[1] = NaN; d[2] = 0.0), w, 0.0, [1.0, 1.0], 0.1)
        @test !(ratio <= 1)
        @test next_step(1.0, ratio) == 0.2
    end

    @testset "a step does not allocate" begin
        w = RKF45(2)
        y = [1.0, 0.0]
        rkf45_step!(oscillator!, w, 0.0, y, 0.1)
        allocations(w, y) = @allocated rkf45_step!(oscillator!, w, 0.0, y, 0.1)
        allocations(w, y)
        @test allocations(w, y) == 0
    end

    @testset "stepping to t = 10 tracks exp(-t) and a harmonic oscillator" begin
        @test integrate(decay!, [1.0], 10.0)[1] ≈ exp(-10) atol = 1e-6
        @test integrate(oscillator!, [1.0, 0.0], 2π) ≈ [1.0, 0.0] atol = 1e-5
    end

    @testset "next_step grows at most 5 times and shrinks at most to a fifth" begin
        @test next_step(1.0, 0.0) == 5.0
        @test next_step(1.0, 1e-12) == 5.0
        @test next_step(1.0, 1e12) == 0.2
        @test next_step(1.0, 1.0) ≈ 0.9
    end

    @testset "hermite! is exact for a cubic" begin
        p(t) = t^3 - 2t + 1
        dp(t) = 3t^2 - 2
        out = [0.0]
        hermite!(out, 0.0, [p(0.0)], [dp(0.0)], 2.0, [p(2.0)], [dp(2.0)], 1.3)
        @test out[1] ≈ p(1.3)
    end

    @testset "resize! changes the dimension" begin
        w = RKF45(1)
        resize!(w, 3)
        @test length(w.ynew) == 3
        f!(d, t, y) = (d .= -y)
        rkf45_step!(f!, w, 0.0, [1.0, 2.0, 3.0], 0.1)
        @test w.ynew ≈ exp(-0.1) .* [1.0, 2.0, 3.0]
    end
end

# What a test sees inside a process or an event, where an error would end the run
const SEEN = Ref{Any}()

caught(f) =
    try
        f()
        nothing
    catch e
        e
    end

@process makes_continuous(f) begin
    SEEN[] = f()
end

@event makes_in_event() begin
    SEEN[] = caught(() -> Variable(1.0; continuous = true))
end

# Run f in a process and return what it returns
function in_process(f)
    SEEN[] = missing
    @simulation begin
        @schedule at 0.0 makes_continuous(f)
        start_simulation()
    end
    return SEEN[]
end

@testset "Continuous variables" begin
    @testset "a continuous variable is a Float64 that its process owns" begin
        v, owned, index, owner, process = in_process() do
            v = Variable(150; continuous = true)
            sim = EventLoom.current_simulation()
            process = EventLoom.current_process()
            v, copy(sim.continuous.owned[process]), v.index, v.owner, process
        end
        @test v isa Variable{Float64}
        @test v[] === 150.0
        @test length(owned) == 1 && owned[1] === v
        @test index == 0
        @test owner === process
        @test EventLoom.iscontinuous(v)
    end

    @testset "every constructor form can make one, keeping the other keywords" begin
        vs, owned = in_process() do
            vs = [Variable{Float64}(2; continuous = true),
                  Variable{Float64}(; continuous = true),
                  Var(3.0f0; continuous = true, history = true, stats = false)]
            sim = EventLoom.current_simulation()
            vs, copy(sim.continuous.owned[EventLoom.current_process()])
        end
        @test [v[] for v in vs] == [2.0, 0.0, 3.0]
        @test all(v -> v isa Variable{Float64} && EventLoom.iscontinuous(v), vs)
        @test length(owned) == 3 && all(map(===, owned, vs))
        @test !isnothing(vs[3].history) && isnothing(vs[3].stats)
    end

    @testset "it can't be made outside a process" begin
        outside = caught(() -> Variable(1.0; continuous = true))
        body = @simulation caught(() -> Variable(1.0; continuous = true))
        SEEN[] = missing
        @simulation begin
            @schedule at 0.0 makes_in_event()
            start_simulation()
        end
        for error in (outside, body, SEEN[])
            @test error isa ArgumentError
            @test occursin("process", error.msg)
        end
    end

    @testset "it is a Float64 with time-weighted data" begin
        errors = in_process() do
            [caught(() -> Variable{Int}(1; continuous = true)),
             caught(() -> Variable{Int}(1.5; continuous = true)),
             caught(() -> Variable{Int}(; continuous = true)),
             caught(() -> Variable(1.0; continuous = true, data = :tally)),
             caught(() -> Variable(1.0; continuous = true, data = :none))]
        end
        @test all(e -> e isa ArgumentError, errors)
    end

    @testset "dt can't be set outside @work_continuously, or read" begin
        set, read, value = in_process() do
            v = Variable(1.0; continuous = true)
            caught(() -> v.dt = 1.0), caught(() -> v.dt), v[]
        end
        @test set isa ArgumentError
        @test occursin("@work_continuously", set.msg)
        @test read isa ArgumentError
        @test value == 1.0
        ordinary = Variable(1.0)
        @test_throws "@work_continuously" ordinary.dt = 1.0
    end

    @testset "ordinary variables are as before" begin
        v = Variable(1)
        @test v isa Variable{Int}
        v[] += 1
        @test v[] == 2
        @test v.index == 0 && isnothing(v.owner)
        @test !EventLoom.iscontinuous(v)
        @test @inferred(Variable(1)) isa Variable{Int}
        @test EventLoom.Simulation().continuous === nothing
    end
end

# Processes and events for "Working continuously"
const CLOG = Any[]          # what processes and events record
const CVARS = Dict{Symbol, Any}()   # variables, by name
const CALLS = Ref(0)        # calls of derivative bodies

@process cooling(k) begin
    v = Variable(1.0; continuous = true)
    @work_continuously until v[] <= 0.5 begin
        v.dt = -k * v[]
    end
    push!(CLOG, (current_time(), v[]))
end

# Decays from 1 for ever, counting its derivative calls
@process decaying(name) begin
    v = Variable(1.0; continuous = true)
    CVARS[name] = v
    push!(CLOG, (name, current_time()))
    @work_continuously begin
        CALLS[] += 1
        v.dt = -v[]
    end
end

@event record(name) begin
    push!(CLOG, (name, current_time(), CVARS[name][]))
end

# x' = y in one process and y' = -x in another; y stops at t = π
@process position() begin
    x = Variable(1.0; continuous = true)
    CVARS[:x] = x
    @work_continuously begin
        x.dt = CVARS[:y][]
    end
end

@process velocity() begin
    y = Variable(0.0; continuous = true)
    CVARS[:y] = y
    @work_continuously until current_time() >= π begin
        y.dt = -CVARS[:x][]
    end
    push!(CLOG, (:stopped, current_time(), y[]))
end

@process done_already() begin
    v = Variable(1.0; continuous = true)
    @work_continuously until v[] > 0 begin
        CALLS[] += 1
        v.dt = -v[]
    end
    push!(CLOG, current_time())
end

@process blows_up() begin
    v = Variable(0.0; continuous = true)
    @work_continuously until v[] > 100 begin
        v.dt = 1 / (1 - current_time())
    end
end

@process not_a_number() begin
    v = Variable(0.0; continuous = true)
    @work_continuously until v[] > 100 begin
        v.dt = NaN
    end
end

# Heats at 1 a unit of time until 10
@process heating() begin
    v = Variable(0.0; continuous = true)
    CVARS[:h] = v
    @work_continuously until v[] >= 10 begin
        v.dt = 1.0
    end
    push!(CLOG, (current_time(), v[]))
end

@event set_value(name, x) begin
    CVARS[name][] = x
end

# The ingot of the furnace model: heats from 150 toward 1500 until target
@process ingot(name, target) begin
    T = Variable(150.0; continuous = true)
    CVARS[name] = T
    @work_continuously until T[] >= target begin
        T.dt = (1500.0 - T[]) * 0.12
    end
    push!(CLOG, (name, current_time(), T[]))
end

"The time an ingot reaches `target`."
ingot_time(target) = log((1500 - 150) / (1500 - target)) / 0.12

@event mark(name) begin
    push!(CLOG, (name, current_time()))
end

# Run a model, clearing what the processes record first
function run_model(f)
    empty!(CLOG)
    empty!(CVARS)
    CALLS[] = 0
    return @simulation f()
end

@testset "Working continuously" begin
    @testset "a process works until its condition holds" begin
        run_model() do
            @schedule at 0.0 cooling(1.0)
            start_simulation()
        end
        @test length(CLOG) == 1
        t, v = CLOG[1]
        @test t ≈ log(2) atol = 1e-6
        @test v <= 0.5
        @test v ≈ exp(-t) atol = 1e-6
    end

    @testset "values at event times follow the solution" begin
        run_model() do
            @schedule at 0.0 decaying(:a)
            for t in (1.0, 2.5, 4.0)
                @schedule at t record(:a)
            end
            start_simulation()
        end
        records = CLOG[2:end]
        @test [r[2] for r in records] == [1.0, 2.5, 4.0]
        for (_, t, v) in records
            @test v ≈ exp(-t) atol = 1e-6
        end
    end

    @testset "fixed steps land on the end" begin
        v = run_model() do
            integration!(step = 0.1)
            @schedule at 0.0 decaying(:a)
            start_simulation(until = 1.0)
            CVARS[:a][]
        end
        @test CALLS[] == 60
        @test v ≈ exp(-1) atol = 1e-6
    end

    @testset "max_step limits fixed steps" begin
        run_model() do
            integration!(step = 1.0, max_step = 0.1)
            @schedule at 0.0 decaying(:a)
            start_simulation(until = 1.0)
        end
        @test CALLS[] == 60
    end

    @testset "max_step limits adaptive steps" begin
        run_model() do
            integration!(max_step = 0.05)
            @schedule at 0.0 decaying(:a)
            start_simulation(until = 1.0)
        end
        @test CALLS[] >= 120
    end

    @testset "processes can read each other's variables" begin
        run_model() do
            integration!(max_step = 0.01)
            @schedule at 0.0 position()
            @schedule at 0.0 velocity()
            @schedule at π record(:x)
            @schedule at 4.0 record(:y)
            @schedule at 4.0 record(:x)
            start_simulation(until = 4.0)
        end
        tagged(tag) = filter(r -> r[1] === tag, CLOG)
        (_, tx, x_at_pi), (_, _, x_at_4) = tagged(:x)
        @test tx == Float64(π)
        @test x_at_pi ≈ -1 atol = 1e-5
        (_, ts, ys), = tagged(:stopped)
        @test π <= ts <= π + 0.01
        # Once stopped, y keeps its last value, and x changes at that rate
        @test tagged(:y) == [(:y, 4.0, ys)]
        @test x_at_4 ≈ cos(ts) + ys * (4.0 - ts) atol = 1e-5
    end

    @testset "a process started later starts integrating then" begin
        run_model() do
            @schedule at 0.0 decaying(:a)
            @schedule at 2.0 decaying(:b)
            @schedule at 3.0 record(:a)
            @schedule at 3.0 record(:b)
            start_simulation(until = 3.0)
        end
        @test (:b, 2.0) in CLOG
        @test CLOG[end - 1][3] ≈ exp(-3) atol = 1e-6
        @test CLOG[end][3] ≈ exp(-1) atol = 1e-6
    end

    @testset "a condition already true returns at once" begin
        run_model() do
            @schedule at 0.0 done_already()
            start_simulation()
        end
        @test CLOG == [0.0]
        @test CALLS[] == 0
    end

    @testset "a condition an event makes true returns at that time" begin
        run_model() do
            @schedule at 0.0 heating()
            @schedule at 1.0 set_value(:h, 20.0)
            start_simulation()
        end
        @test CLOG == [(1.0, 20.0)]
    end

    @testset "with no condition and no events the run ends" begin
        t, waiting, process = run_model() do
            @schedule at 1.0 decaying(:a)
            start_simulation()
            current_time(), waiting_processes(), CVARS[:a].owner
        end
        @test t == 1.0
        @test waiting == [process]
        @test process.state === :working
        @test CALLS[] == 0
    end

    @testset "ended processes are forgotten" begin
        owned = run_model() do
            for t in 0.0:2.0
                @schedule at t cooling(2.0)
            end
            start_simulation()
            EventLoom.current_simulation().continuous.owned
        end
        @test length(CLOG) == 3
        @test isempty(owned)
    end

    @testset "statistics count the value over each step" begin
        m = run_model() do
            integration!(max_step = 0.001)
            @schedule at 0.0 decaying(:a)
            start_simulation(until = 5.0)
            EventLoom.mean(CVARS[:a].stats)
        end
        @test m ≈ (1 - exp(-5)) / 5 atol = 1e-2
    end

    @testset "statistics count half of each step at each end's value" begin
        # A straight line: the mean is exact with fixed steps of 0.5
        m = Ref(NaN)
        @process rising() begin
            v = Variable(0.0; continuous = true)
            @work_continuously until v[] >= 10.0 begin
                v.dt = 1.0
            end
            m[] = v.stats.mean
        end
        @simulation begin
            integration!(step = 0.5)
            @schedule at 0.0 rising()
            start_simulation()
        end
        @test m[] ≈ 5.0 atol = 1e-9
        # Default adaptive steps: close to the exact mean
        m = run_model() do
            @schedule at 0.0 decaying(:a)
            start_simulation(until = 5.0)
            EventLoom.mean(CVARS[:a].stats)
        end
        @test m ≈ (1 - exp(-5)) / 5 rtol = 1e-2   # left-point: 12% high
    end

    @testset "integration! checks its settings" begin
        @simulation begin
            @test_throws ArgumentError integration!(step = 0)
            @test_throws ArgumentError integration!(max_step = -1.0)
            @test_throws ArgumentError integration!(initial_step = 0.0)
            @test_throws ArgumentError integration!(abstol = -1)
            @test_throws ArgumentError integration!(reltol = -1e-3)
            integration!(step = 0.5, max_step = 2.0, abstol = 1e-8, reltol = 1e-4,
                         initial_step = 0.25)
            cs = EventLoom.current_simulation().continuous
            @test (cs.step, cs.max_step, cs.w.abstol, cs.w.reltol, cs.h) ==
                  (0.5, 2.0, 1e-8, 1e-4, 0.25)
        end
    end

    @testset "bad forms of @work_continuously" begin
        @test_throws ArgumentError @macroexpand @work_continuously unless x begin end
        @test_throws ArgumentError @macroexpand @work_continuously until x
        @test_throws ArgumentError @macroexpand @work_continuously
        @test_throws ArgumentError @macroexpand @work_continuously x = 1
    end

    @testset "it works only in a process" begin
        @test_throws "within a process" @simulation @work_continuously begin end
    end

    @testset "a failed integration stops the run" begin
        for (process, message) in ((blows_up, "step size fell below"),
                                   (not_a_number, "not finite"))
            err = caught() do
                run_model() do
                    @schedule at 0.0 process()
                    start_simulation()
                end
            end
            @test err isa TaskFailedException
            @test occursin(message, sprint(showerror, err))
            @test occursin("continuous integration failed at time", sprint(showerror, err))
        end
    end

    @testset "dt can't be set for a variable outside the state vector" begin
        errors = in_process() do
            v = Variable(1.0; continuous = true)
            other = Variable(1.0; continuous = true)
            cs = EventLoom.current_simulation().continuous
            cs.evaluating = true
            setfield!(v, :index, 1)
            beyond = caught(() -> v.dt = 1.0)
            push!(cs.vars, other)
            push!(cs.dydt, 0.0)
            wrong = caught(() -> v.dt = 1.0)
            cs.evaluating = false
            empty!(cs.vars), empty!(cs.dydt)
            setfield!(v, :index, 0)
            [beyond, wrong]
        end
        @test all(e -> e isa ArgumentError && occursin("@work_continuously", e.msg),
                  errors)
    end
end

@testset "Crossings" begin
    @testset "an ingot stops at the exact time it reaches its target" begin
        run_model() do
            @schedule at 0.0 ingot(:a, 900.0)
            start_simulation()
        end
        (_, t, T), = CLOG
        @test t ≈ ingot_time(900.0) atol = 1e-6
        @test T >= 900.0
    end

    @testset "with fixed steps too" begin
        run_model() do
            integration!(step = 0.5)
            @schedule at 0.0 ingot(:a, 900.0)
            start_simulation()
        end
        (_, t, T), = CLOG
        @test t ≈ ingot_time(900.0) atol = 1e-4
        @test T >= 900.0
    end

    @testset "ingots with different targets each stop at their own time" begin
        run_model() do
            @schedule at 0.0 ingot(:a, 1200.0)
            @schedule at 0.0 ingot(:b, 900.0)
            start_simulation()
        end
        @test [r[1] for r in CLOG] == [:b, :a]
        for (name, target) in ((:a, 1200.0), (:b, 900.0))
            (_, t, T), = filter(r -> r[1] === name, CLOG)
            @test t ≈ ingot_time(target) atol = 1e-6
            @test T >= target
        end
    end

    @testset "crossings at the same time resume in the order they started" begin
        run_model() do
            @schedule at 0.0 ingot(:a, 900.0)
            @schedule at 0.0 ingot(:b, 900.0)
            start_simulation()
        end
        @test [r[1] for r in CLOG] == [:a, :b]
        @test CLOG[1][2] == CLOG[2][2]
        @test CLOG[1][2] ≈ ingot_time(900.0) atol = 1e-6
    end

    @testset "a crossing at the time of an event" begin
        run_model() do
            @schedule at 0.0 ingot(:a, 900.0)
            @schedule at ingot_time(900.0) mark(:event)
            start_simulation()
        end
        @test sort([r[1] for r in CLOG]) == [:a, :event]
        times = [r[2] for r in CLOG]
        @test issorted(times)
        @test all(t -> isapprox(t, ingot_time(900.0); atol = 1e-6), times)
    end
end

# Processes and events for "Control of continuous processes"
const NOTICES = Dict{Symbol, Any}()     # notices of interrupted processes, by name

# An ingot that heats in a pit, which it gives back when it ends
@process pit_ingot(pits, name, target) begin
    @with_resource pits begin
        T = Variable(150.0; continuous = true)
        CVARS[name] = T
        @work_continuously until T[] >= target begin
            T.dt = (1500.0 - T[]) * 0.12
        end
        push!(CLOG, (name, current_time(), T[]))
    end
end

@event cancel_it(p) begin
    push!(CLOG, (:cancelled, cancel(p)))
end

@event interrupt_it(name, p) begin
    notice = interrupt(p)
    NOTICES[name] = notice
    push!(CLOG, (:interrupted, current_time(), p.state, notice.time, CVARS[name][]))
end

@event resume_it(name, p) begin
    resume(p, NOTICES[name])
end

@event reschedule(p) begin
    push!(CLOG, (:schedule, caught(() -> @schedule now p)))
    push!(CLOG, (:resume, caught(() -> resume(p, p.notice))))
end

@event stop_now() begin
    stop_simulation()
end

# Decays from 1 until it reaches target
@process decay_to(name, target) begin
    v = Variable(1.0; continuous = true)
    CVARS[name] = v
    @work_continuously until v[] <= target begin
        v.dt = -v[]
    end
    push!(CLOG, (name, current_time(), v[]))
end

@event inner_run() begin
    @simulation begin
        @schedule at 0.0 ingot(:inner, 900.0)
        start_simulation()
        push!(CLOG, (:inner_continuous, EventLoom.current_simulation().continuous !== nothing))
    end
end

# Fail in the derivative body, or the condition, once t > 1
@process failing(in_condition) begin
    v = Variable(1.0; continuous = true)
    late() = current_time() > 1 && throw(DomainError(current_time(), "too late"))
    try
        @work_continuously until (in_condition && late(); v[] <= 0.01) begin
            in_condition || late()
            v.dt = -v[]
        end
    finally
        push!(CLOG, :finally)
    end
end

const STOP = Ref(false)      # whether stopping will stop the simulation, once

stop_once() = STOP[] && (STOP[] = false; stop_simulation(true))

# Decays from 1 to 0.1, stopping the simulation once below 0.5, in the derivative body
# or the condition
@process stopping(in_condition) begin
    v = Variable(1.0; continuous = true)
    CVARS[:s] = v
    @work_continuously until (in_condition && v[] < 0.5 && stop_once(); v[] <= 0.1) begin
        !in_condition && v[] < 0.5 && stop_once()
        v.dt = -v[]
    end
    push!(CLOG, (:s, current_time(), v[]))
end

# Rises at 1 a unit of time until 10, reading its statistics and history, and those of an
# ordinary variable, in the derivative body and the condition if `reading`
@process rising(reading) begin
    n = Variable(3; history = true)
    v = Variable(0.0; continuous = true, history = true)
    peek() = reading && (v.stats; v.history; n.stats; n.history)
    @work_continuously until (peek(); v[] >= 10.0) begin
        peek()
        v.dt = 1.0
    end
    CVARS[:v], CVARS[:n] = v, n
end

"The time of the crossing of `name` in `CLOG`."
crossing_time(name) = only(r[2] for r in CLOG if r[1] === name)

@testset "Control of continuous processes" begin
    @testset "cancel gives back the resource, and others carry on" begin
        pits = Resource(2, "pits")
        local p
        run_model() do
            p = pit_ingot(pits, :a, 900.0)
            @schedule at 0.0 p
            @schedule at 0.0 ingot(:b, 900.0)
            @schedule at 1.0 cancel_it(p)
            start_simulation()
        end
        @test pits.available[] == pits.units
        @test p.state === :terminated
        @test (:cancelled, true) in CLOG
        @test !any(r -> r[1] === :a, CLOG)
        @test crossing_time(:b) ≈ ingot_time(900.0) atol = 1e-6
    end

    @testset "interrupt holds the value, and resume carries on" begin
        local p
        run_model() do
            p = ingot(:a, 900.0)
            @schedule at 0.0 p
            @schedule at 1.0 interrupt_it(:a, p)
            @schedule at 2.0 record(:a)
            @schedule at 3.0 record(:a)
            @schedule at 3.0 resume_it(:a, p)
            start_simulation()
        end
        (_, t, state, time, value) = CLOG[1]
        @test (t, state, time) == (1.0, :interrupted, 0.0)
        @test value ≈ 1500 - 1350 * exp(-0.12) atol = 1e-6
        @test CLOG[2] == (:a, 2.0, value)
        @test CLOG[3] == (:a, 3.0, value)
        @test length(CLOG) == 4 && CLOG[4][1] === :a
        @test CLOG[4][2] ≈ ingot_time(900.0) + 2.0 atol = 1e-6
        @test p.state === :terminated
    end

    @testset "a process working continuously can't be scheduled or resumed" begin
        run_model() do
            p = ingot(:a, 900.0)
            @schedule at 0.0 p
            @schedule at 1.0 reschedule(p)
            start_simulation()
        end
        for name in (:schedule, :resume)
            (_, err), = filter(r -> r[1] === name, CLOG)
            @test err isa ArgumentError && occursin("continuously", err.msg)
        end
        @test crossing_time(:a) ≈ ingot_time(900.0) atol = 1e-6
    end

    # The crossing time of an uninterrupted run
    run_model() do
        @schedule at 0.0 decay_to(:d, 0.1)
        start_simulation()
    end
    whole = crossing_time(:d)
    @test whole ≈ log(10) atol = 1e-5

    @testset "until, then another run, carries on integrating" begin
        local at_one
        run_model() do
            @schedule at 0.0 decay_to(:d, 0.1)
            start_simulation(until = 1.0)
            at_one = CVARS[:d][]
            start_simulation()
        end
        @test at_one ≈ exp(-1) atol = 1e-6
        @test crossing_time(:d) ≈ whole atol = 1e-6
    end

    @testset "stop_simulation, then another run, carries on integrating" begin
        local at_two
        run_model() do
            @schedule at 0.0 decay_to(:d, 0.1)
            @schedule at 2.0 stop_now()
            start_simulation()
            at_two = (current_time(), CVARS[:d][])
            start_simulation()
        end
        @test at_two[1] == 2.0
        @test at_two[2] ≈ exp(-2) atol = 1e-6
        @test crossing_time(:d) ≈ whole atol = 1e-6
    end

    @testset "stop_simulation in a derivative body or condition stops the run" begin
        for in_condition in (false, true)
            local status, t, value, integrating, again
            run_model() do
                STOP[] = true
                p = stopping(in_condition)
                @schedule at 0.0 p
                status = start_simulation()
                t, value = current_time(), CVARS[:s][]
                integrating = EventLoom._integrating(EventLoom.current_simulation(), p)
                again = start_simulation()
            end
            @test status === true
            @test 0.0 < t <= log(2)
            @test value ≈ exp(-t) atol = 1e-6     # the accepted value, not a trial one
            @test integrating
            @test again === nothing
            @test crossing_time(:s) ≈ whole atol = 1e-5
        end
    end

    @testset "a value set by an event is a sudden change" begin
        run_model() do
            @schedule at 0.0 decaying(:d)
            @schedule at 1.0 set_value(:d, 1.0)
            @schedule at 2.0 record(:d)
            @schedule at 3.0 record(:d)
            start_simulation(until = 4.0)
        end
        records = filter(r -> length(r) == 3, CLOG)
        @test [r[2] for r in records] == [2.0, 3.0]
        @test records[1][3] ≈ exp(-1) atol = 1e-6
        @test records[2][3] ≈ exp(-2) atol = 1e-6
    end

    @testset "reading statistics at trial times records nothing" begin
        recorded = map((false, true)) do reading
            run_model() do
                @schedule at 0.0 rising(reading)
                start_simulation()
                map((CVARS[:v], CVARS[:n])) do var
                    (var.stats.n, var.stats.mean, var.stats.max,
                     copy(var.history.data), copy(var.history.durations))
                end
            end
        end
        @test recorded[2] == recorded[1]
        @test recorded[2][1][1] ≈ 10.0
    end

    @testset "cancelling an interrupted continuous process ends it" begin
        local p, owned
        pits = Resource(1, "pits")
        run_model() do
            p = pit_ingot(pits, :a, 900.0)
            @schedule at 0.0 p
            @schedule at 1.0 interrupt_it(:a, p)
            @schedule at 2.0 cancel_it(p)
            start_simulation()
            owned = EventLoom.current_simulation().continuous.owned
        end
        @test (:cancelled, true) in CLOG
        @test p.state === :terminated
        @test pits.available[] == pits.units    # its finally blocks ran
        @test !haskey(owned, p)
    end

    @testset "an ended process's stored failure is forgotten" begin
        failures = in_process() do
            sim = EventLoom.current_simulation()
            Variable(1.0; continuous = true)
            cs = sim.continuous
            cs.failures[EventLoom.current_process()] =
                EventLoom._ContinuousFailure(ErrorException("x"), [])
            cs.failures
        end
        @test isempty(failures)
    end

    @testset "a nested simulation integrates on its own" begin
        outer = Simulation()
        empty!(CLOG), empty!(CVARS)
        @simulation outer begin
            @schedule at 5.0 inner_run()
            start_simulation()
        end
        @test outer.continuous === nothing
        @test (:inner_continuous, true) in CLOG
        @test crossing_time(:inner) ≈ ingot_time(900.0) atol = 1e-6
    end

    @testset "an error in a derivative or condition fails its process" begin
        for in_condition in (false, true)
            err = caught() do
                run_model() do
                    @schedule at 0.0 failing(in_condition)
                    @schedule at 0.0 decaying(:other)
                    start_simulation()
                end
            end
            @test err isa TaskFailedException
            pe = err.task.exception
            @test pe isa EventLoom.ProcessError
            @test pe.exception isa DomainError
            @test startswith(pe.process.name, "failing(")
            @test 0.0 < pe.time <= 1.0
            @test :finally in CLOG
            @test pe.process.state === :terminated
            failure = EventLoom._ContinuousFailure(pe.exception, pe.backtrace)
            @test startswith(sprint(showerror, failure),
                             "in @work_continuously: DomainError")
        end
    end
end

# A heater whose temperature rises at 1 a unit of time, with or without a condition
const HEAT = Ref{Any}(nothing)
const STARTED = Float64[]

@process heater(limit) begin
    v = Variable(0.0; continuous = true)
    HEAT[] = v
    if isnothing(limit)
        @work_continuously begin
            v.dt = 1.0
        end
    else
        @work_continuously until v[] >= limit begin
            v.dt = 1.0
        end
    end
end

@activity warm(level) begin
    @when !isnothing(HEAT[]) && HEAT[][] >= level
    @start push!(STARTED, current_time())
    @duration 0.0
end

@activity odd() begin
    @when !isnothing(HEAT[]) && (HEAT[][] >= 3.0 ? :yes : false)
    @duration 0.0
end

@testset "@when during integration" begin
    function when_model(f)
        HEAT[] = nothing
        empty!(STARTED)
        @simulation f()
    end

    @testset "an activity starts when its condition becomes true" begin
        when_model() do
            @schedule at 0.0 heater(10.0)
            @schedule at 0.0 warm(5.0)
            start_simulation()
        end
        @test length(STARTED) == 1
        @test STARTED[1] ≈ 5.0 atol = 1e-6
    end

    @testset "several activities start in time order" begin
        when_model() do
            @schedule at 0.0 heater(10.0)
            @schedule at 0.0 warm(7.5)
            @schedule at 0.0 warm(2.5)
            start_simulation()
        end
        @test STARTED ≈ [2.5, 7.5] atol = 1e-6
    end

    @testset "integration carries on for a waiting activity" begin
        t = when_model() do
            @schedule at 0.0 heater(nothing)
            @schedule at 0.0 warm(4.0)
            start_simulation()
            current_time()
        end
        @test STARTED ≈ [4.0] atol = 1e-6
        @test t ≈ 4.0 atol = 1e-6    # then nothing is left to wait for
    end

    @testset "a condition that isn't true or false stops the run" begin
        # Only integration takes the heater to 3, where the condition gives :yes
        err = caught() do
            when_model() do
                @schedule at 0.0 heater(nothing)
                @schedule at 0.0 odd()
                start_simulation()
            end
        end
        @test err isa TaskFailedException
        @test occursin("must be true or false, got yes", sprint(showerror, err))
    end
end
