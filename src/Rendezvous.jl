#  _____                 _   _                             _ _   |  Events and processes
# | ____|_   _____ _ __ | |_| |    ___   ___  _ __ ___    (_) |  |  woven together
# |  _| \ \ / / _ \ '_ \| __| |   / _ \ / _ \| '_ ` _ \   | | |  |
# | |___ \ V /  __/ | | | |_| |__| (_) | (_) | | | | | |_ | | |  |  M. Douglas Williams
# |_____| \_/ \___|_| |_|\__|_____\___/ \___/|_| |_| |_(_)/ |_|  |  and other contributors
#                                                       |__/     |
#
# A discrete-event simulation engine and language in Julia.
#
# Licensed under the MIT License. See LICENSE.md file in the project root for full license
# information.

"""
    Message <: AbstractMessage

Represents a message being sent to a process.

# Fields
- `time::Float64` - the time the message was sent
- `caller::Process` - the process sending the message
- `name::Symbol` - the type of message being sent
- `args::Array{Any, 1}` - the arguments for the message
"""
struct Message <: AbstractMessage
    time::Float64
    caller::Process
    name::Symbol
    args::Array{Any, 1}
end

"""
    rendezvous(process::Process)

Check for interprocess communications rendezvous. Returns the message and
acceptor and a Boolean indicating whether a rendezvous will occur. The first
two returned values are nothing if the Boolean is false.
"""
function rendezvous(process::Process)
    for (i, message) in enumerate(process.queue)
        for acceptor in process.acceptors
            if acceptor.name == message.name
                deleteat!(process.queue, i)
                return (message, acceptor, true)
            end
        end
    end
    return (nothing, nothing, false)
end

"""
    _accepts(process::Process, name::Symbol)

Return `true` if `process` is waiting in [`@accept`](@ref) for a message called
`name`, and isn't already scheduled to take one.
"""
_accepts(process::Process, name::Symbol) =
    process.state === :accepting && isnothing(process.scheduled_in) &&
    any(acceptor -> acceptor.name === name, process.acceptors)

"""
    _await_rendezvous(process::Process)

Wait in `process`, in the `:accepting` state, until a message one of its
acceptors takes is in its queue, and return that message and acceptor. A
message already queued is taken at once, without waiting.
"""
function _await_rendezvous(process::Process)
    while true
        message, acceptor, accepted = rendezvous(process)
        accepted && return (message, acceptor)
        process_state!(process, :accepting)
        _pause!(process)
    end
end

"""
Send `response` to the sender of `message` and let it continue now, unless it
was cancelled while it waited.
"""
function _reply!(message::Message, response)
    caller = message.caller
    sending = caller.sending
    !isnothing(sending) && sending[2] === message || return nothing
    caller.sending = nothing
    caller.response = response
    schedule_immediate(caller.notice)
    return nothing
end

"""
    _accept(process::Process, name::Symbol)

Wait until `process` receives a message called `name`, then reschedule its
sender with a `nothing` response and return the sender. Used by the
[`@accept`](@ref) form without a body.
"""
function _accept(process::Process, name::Symbol)
    # A new array each time, so processes never share their acceptors
    process.acceptors = [Acceptor(name, nothing)]
    message, _ = _await_rendezvous(process)
    _reply!(message, nothing)
    return message.caller
end

"""
    @accept <caller> <signature>

Accept a message from `caller` with the given `signature`, which has no
arguments, e.g. `@accept caller ping()`. The sender receives `nothing` as its
response.

`caller` is set, in the enclosing scope, to the process instance that sent the
message, and is also the value of the `@accept` expression.

If no such message is waiting, the process waits for one in the `:accepting`
state. Messages with other names stay queued for a later `@accept`. A waiting
process can be taken out of the wait with [`interrupt`](@ref); when it is
resumed, it waits again.
"""
macro accept(caller::Symbol, sig)
    @capture(sig, f_Symbol()) ||
        throw(ArgumentError("@accept: the second argument must be a " *
                            "signature with no arguments, such as ping(), " *
                            "given $sig"))
    return :($(esc(caller)) = _accept(current_process(), $(QuoteNode(f))))
end

"""
    @accept <caller> <signature> begin
        <body>
    end

Accept a message from `caller` with the given `signature`, run the body, and
send its value to the sender as the response. The sender waits until the body
has finished, so the body can take simulated time, for example with
[`work`](@ref). The value of the `@accept` expression is the response. A
`return` in the body ends only the body, not the process, and gives the
response.

The `signature` is <name>(<arg>...) where `name` is the name associated with
the message and the `arg`s are bound to the corresponding values in the
message. `caller` is bound, in the body, to the process that sent it.

The process waits for the message as with `@accept` without a body.
"""
macro accept(caller::Symbol, sig, body)
    @capture(sig, f_Symbol(xs__)) ||
        throw(ArgumentError("@accept: the second argument must be a " *
                            "signature such as add(x, y), given $sig"))
    name = QuoteNode(f)
    args = Expr(:tuple, caller, xs...)
    proc = Expr(:->, args, body)
    quote
        let process = current_process()
            # A new array each time, so processes never share their acceptors
            process.acceptors = [Acceptor($name, $(esc(proc)))]
            message, acceptor = _await_rendezvous(process)
            response = acceptor.proc(message.args...)
            _reply!(message, response)
            response
        end
    end
end

"""
    _send(sender::Process, callee::Process, name::Symbol, args::Vector{Any})

Put the message `name(args...)` in the queue of `callee`, wake `callee` if it
is waiting in [`@accept`](@ref) for it, and wait in `sender`, in the
`:delayed` state, until it is accepted. Return the response.
"""
function _send(sender::Process, callee::Process, name::Symbol, args::Vector{Any})
    callee === sender &&
        throw(ArgumentError("$sender can't send $name to itself"))
    callee.state === :terminated &&
        throw(ArgumentError("$callee has terminated, so it can't accept $name"))
    message = Message(current_time(), sender, name, args)
    push!(callee.queue, message)
    sender.sending = (callee, message)
    _accepts(callee, name) && schedule_immediate(callee.notice)
    process_state!(sender, :delayed)
    _pause!(sender)
    return sender.response
end

"""
    @send <callee> <name>(<arg>...)

Send the message `name(args...)` from the current process to the process
`callee`, and wait until `callee` accepts it with [`@accept`](@ref). Returns
the response: the value of the `@accept` body, or `nothing` for an `@accept`
without a body. Must be called within a process.

The message waits in `callee`'s queue until `callee` reaches an `@accept` for
it, so sending doesn't disturb a process that is working, holding or
suspended. Sending to a process that has terminated, or to the sending process
itself, throws an `ArgumentError`.
"""
macro send(callee, sig)
    if !(isa(callee, Symbol) ||
         isa(callee, Expr))
        throw(ArgumentError("@send: the first argument must be a symbol or " *
                            "expression, given $callee"))
    end
    if !(isa(sig, Expr) &&
             sig.head === :call &&
             length(sig.args) > 0 &&
             isa(sig.args[1], Symbol))
        throw(ArgumentError("@send: the second argument must be a signature " *
                            "such as add(2, 3), given $sig"))
    end
    name = QuoteNode(sig.args[1])
    quote
        let sender = current_process()
            isnothing(sender) && error("@send must be called within a process")
            _send(sender, $(esc(callee)), $name,
                  Any[sender, $(esc.(sig.args[2:end])...)])
        end
    end
end
