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
