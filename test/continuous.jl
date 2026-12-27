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
