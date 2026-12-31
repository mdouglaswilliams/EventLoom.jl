#  _____                 _   _                             _ _   |  Events and processes
# | ____|_   _____ _ __ | |_| |    ___   ___  _ __ ___    (_) |  |  woven together
# |  _| \ \ / / _ \ '_ \| __| |   / _ \ / _ \| '_ ` _ \   | | |  |
# | |___ \ V /  __/ | | | |_| |__| (_) | (_) | | | | | |_ | | |  |  M. Douglas Williams
# |_____| \_/ \___|_| |_|\__|_____\___/ \___/|_| |_| |_(_)/ |_|  |  and other contributors
#                                                       |__/     |
#
# A discrete-event and continuous simulation engine and language in Julia.
#
# Licensed under the MIT License. See LICENSE.md file in the project root for full license
# information.

# Numerical integration of dy/dt = f(t, y). Nothing here knows about simulations.

"""
    RKF45(n::Int)

The settings and work buffers of the Runge–Kutta–Fehlberg 4(5) method for a state vector
of length `n`, so that a step allocates nothing. `resize!` changes the length.

# Fields

- `abstol::Float64`, `reltol::Float64`: the error tolerated in each component is
  `abstol + reltol * |y|`; the defaults are 1e-6 and 0.0
- `ynew::Vector{Float64}`: the solution at the end of the last step
- `f0::Vector{Float64}`: the derivative at the start of the last step
- `k2`, `k3`, `k4`, `k5`, `k6`, `ytmp`: working storage for the stages (`f0` is the
  first stage)
"""
mutable struct RKF45
    abstol::Float64
    reltol::Float64
    const ynew::Vector{Float64}
    const f0::Vector{Float64}
    const k2::Vector{Float64}
    const k3::Vector{Float64}
    const k4::Vector{Float64}
    const k5::Vector{Float64}
    const k6::Vector{Float64}
    const ytmp::Vector{Float64}

    RKF45(n::Int) = new(1e-6, 0.0, ntuple(_ -> zeros(n), 8)...)
end

function Base.resize!(w::RKF45, n::Int)
    for buffer in (w.ynew, w.f0, w.k2, w.k3, w.k4, w.k5, w.k6, w.ytmp)
        resize!(buffer, n)
    end
    return w
end

"""
    rkf45_step!(f!, w::RKF45, t, y, h) -> Float64

Take one step of size `h` from `(t, y)`, where `f!(dydt, t, y)` fills `dydt`. The
fifth-order solution is left in `w.ynew` and the derivative at `(t, y)` in `w.f0`; `y` is
not changed. Return the error ratio, the largest over the components of the difference
between the fourth- and fifth-order solutions divided by `w.abstol + w.reltol * |y|`. The
step is within tolerance if the ratio is at most 1. It is `Inf` if the difference is not
a number.
"""
function rkf45_step!(f!::F, w::RKF45, t::Float64, y::Vector{Float64},
                     h::Float64) where {F}
    (; ynew, f0, k2, k3, k4, k5, k6, ytmp) = w
    n = length(y)
    f!(f0, t, y)
    for i in 1:n
        ytmp[i] = y[i] + h * (1/4 * f0[i])
    end
    f!(k2, t + h/4, ytmp)
    for i in 1:n
        ytmp[i] = y[i] + h * (3/32 * f0[i] + 9/32 * k2[i])
    end
    f!(k3, t + 3h/8, ytmp)
    for i in 1:n
        ytmp[i] = y[i] + h * (1932/2197 * f0[i] - 7200/2197 * k2[i] +
                              7296/2197 * k3[i])
    end
    f!(k4, t + 12h/13, ytmp)
    for i in 1:n
        ytmp[i] = y[i] + h * (439/216 * f0[i] - 8 * k2[i] + 3680/513 * k3[i] -
                              845/4104 * k4[i])
    end
    f!(k5, t + h, ytmp)
    for i in 1:n
        ytmp[i] = y[i] + h * (-8/27 * f0[i] + 2 * k2[i] - 3544/2565 * k3[i] +
                              1859/4104 * k4[i] - 11/40 * k5[i])
    end
    f!(k6, t + h/2, ytmp)

    ratio = 0.0
    for i in 1:n
        yi = y[i]
        # The fifth-order solution, and its difference from the fourth-order one
        ynew[i] = yi + h * (16/135 * f0[i] + 6656/12825 * k3[i] +
                            28561/56430 * k4[i] - 9/50 * k5[i] + 2/55 * k6[i])
        err = abs(h * (1/360 * f0[i] - 128/4275 * k3[i] - 2197/75240 * k4[i] +
                       1/50 * k5[i] + 2/55 * k6[i]))
        if isnan(err)
            ratio = Inf
        elseif err > 0  # no error is no error, even if the tolerance is zero
            ratio = max(ratio, err / (w.abstol + w.reltol * abs(yi)))
        end
    end
    return ratio
end

"""
    next_step(h, ratio) -> Float64

Return the step size to try after a step of size `h` with error ratio `ratio` (see
[`rkf45_step!`](@ref)): `h` scaled by `0.9 * ratio^(-1/5)`, but by no more than 5 and no
less than 0.2.
"""
function next_step(h::Float64, ratio::Float64)
    return h * clamp(0.9 * ratio^(-1/5), 0.2, 5.0)  # a ratio of 0 gives 5h
end

"""
    hermite!(out, t0, y0, f0, t1, y1, f1, t)

Set `out` to the value at `t` of the cubic that has, in each component, the values `y0`
and `y1` and the derivatives `f0` and `f1` at the times `t0` and `t1`.
"""
function hermite!(out::Vector{Float64}, t0::Float64, y0::Vector{Float64},
                  f0::Vector{Float64}, t1::Float64, y1::Vector{Float64},
                  f1::Vector{Float64}, t::Float64)
    h = t1 - t0
    s = (t - t0) / h
    h00 = (1 + 2s) * (1 - s)^2
    h10 = s * (1 - s)^2
    h01 = s^2 * (3 - 2s)
    h11 = s^2 * (s - 1)
    for i in eachindex(out)
        out[i] = h00 * y0[i] + h10 * h * f0[i] + h01 * y1[i] + h11 * h * f1[i]
    end
    return out
end
