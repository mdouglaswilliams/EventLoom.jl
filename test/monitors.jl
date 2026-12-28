# Tests of simulation monitors, included by runtests.jl; this file also runs alone.
using EventLoom, Test

const MTIMES = Float64[]                # the times a monitor was called
const MVALUES = Float64[]               # and a variable's value then
const MVAR = Ref{Any}(nothing)

@event mtick() begin end

@process mworker() begin
    work(1.0)
    work(1.0)
end

@process mheater() begin
    v = Variable(0.0; continuous = true)
    MVAR[] = v
    @work_continuously until v[] >= 2.0 begin
        v.dt = 1.0
    end
end

"A monitor that is a callable object: it counts its calls."
struct Counter
    n::Base.RefValue{Int}
end
(c::Counter)() = (c.n[] += 1; nothing)

"Return the exception `f()` throws, or `nothing`."
mcaught(f) =
    try
        f()
        nothing
    catch e
        e
    end

function record_time()
    push!(MTIMES, current_time())
    return nothing
end

@testset "Monitors" begin
    function monitored(f)
        empty!(MTIMES)
        empty!(MVALUES)
        MVAR[] = nothing
        @simulation f()
    end

    @testset "called after each event" begin
        monitored() do
            monitor!(record_time)
            @schedule at 1.0 mtick()
            @schedule at 2.0 mtick()
            @schedule at 2.0 mtick()
            start_simulation()
        end
        @test MTIMES == [1.0, 2.0, 2.0]
    end

    @testset "called after each stretch of a process" begin
        monitored() do
            monitor!(record_time)
            @schedule at 0.0 mworker()
            start_simulation()
        end
        @test MTIMES == [0.0, 1.0, 2.0]
    end

    @testset "called after each integration step, with its values" begin
        monitored() do
            integration!(step = 0.5)
            monitor!() do
                record_time()
                isnothing(MVAR[]) || push!(MVALUES, MVAR[][])
            end
            @schedule at 0.0 mheater()
            start_simulation()
        end
        # The process starts, four steps, then it ends at 2
        @test MTIMES ≈ [0.0, 0.5, 1.0, 1.5, 2.0, 2.0]
        @test MVALUES ≈ [0.0, 0.5, 1.0, 1.5, 2.0, 2.0]
    end

    @testset "set from a process" begin
        monitored() do
            @process starter() begin
                monitor!(record_time)
                work(1.0)
            end
            @schedule at 0.0 starter()
            start_simulation()
        end
        @test MTIMES == [0.0, 1.0]
    end

    @testset "removed with nothing" begin
        monitored() do
            monitor!(record_time)
            @schedule at 1.0 mtick()
            @event stop_monitoring() begin
                monitor!(nothing)
            end
            @schedule at 2.0 stop_monitoring()
            @schedule at 3.0 mtick()
            start_simulation()
        end
        @test MTIMES == [1.0]
    end

    @testset "stop_simulation in a monitor stops the run" begin
        status = monitored() do
            monitor!() do
                record_time()
                current_time() >= 2.0 && stop_simulation(true)
            end
            for t in 1.0:5.0
                @schedule at t mtick()
            end
            start_simulation()
        end
        @test status === true
        @test MTIMES == [1.0, 2.0]
    end

    @testset "stop_simulation in a monitor stops integration" begin
        t = monitored() do
            integration!(step = 0.5)
            monitor!() do
                current_time() >= 1.0 && stop_simulation()
            end
            @schedule at 0.0 mheater()
            start_simulation()
            current_time()
        end
        @test t ≈ 1.0
        @test MVAR[][] ≈ 1.0
    end

    @testset "an error in a monitor stops the run" begin
        err = mcaught() do
            monitored() do
                monitor!(() -> error("monitor broke"))
                @schedule at 1.0 mtick()
                start_simulation()
            end
        end
        @test err isa TaskFailedException
        @test occursin("monitor broke", sprint(showerror, err))
    end

    @testset "a nested simulation has its own monitor" begin
        monitored() do
            monitor!(record_time)
            @event nested() begin
                @simulation begin
                    @schedule at 5.0 mtick()
                    start_simulation()
                end
            end
            @schedule at 1.0 nested()
            start_simulation()
        end
        @test MTIMES == [1.0]
    end

    @testset "an event scheduled by a monitor during integration" begin
        # The clock must never go back: the event runs at 1.2, after the steps to it
        scheduled = Ref(false)
        monitored() do
            integration!(step = 0.5)
            monitor!() do
                record_time()
                if !scheduled[] && current_time() >= 1.0
                    scheduled[] = true
                    @schedule at 1.2 mtick()
                end
            end
            @schedule at 0.0 mheater()
            @schedule at 5.0 mtick()
            start_simulation()
        end
        @test issorted(MTIMES)
        @test 1.2 in MTIMES
    end

    @testset "called when the clock moves to until" begin
        monitored() do
            monitor!(record_time)
            @schedule at 1.0 mtick()
            @schedule at 2.0 mtick()
            start_simulation(until = 3.5)
        end
        @test MTIMES == [1.0, 2.0, 3.5]
    end

    @testset "a callable object as a monitor" begin
        counter = Counter(Ref(0))
        monitored() do
            monitor!(counter)
            @schedule at 1.0 mtick()
            start_simulation()
        end
        @test counter.n[] == 1
    end

    @testset "monitor! needs a simulation" begin
        @test_throws ErrorException monitor!(record_time)
    end
end
