# Build the documentation. From the repository's root folder:
#
#     julia --project=docs -e 'using Pkg; Pkg.instantiate()'
#     julia --project=docs docs/make.jl
#
# The pages are written to docs/build; open docs/build/index.html to read them.

ENV["GKSwstype"] = "100"        # let Plots (GR) draw without a display

using Documenter
using EventLoom
using Plots                     # loads plot_history, used in the examples

makedocs(
    sitename = "EventLoom.jl",
    authors = "M. Douglas Williams and other contributors",
    modules = [EventLoom],
    repo = Remotes.GitHub("mdouglaswilliams", "EventLoom.jl"),   # for source links
    format = Documenter.HTML(
        prettyurls = get(ENV, "CI", nothing) == "true",
        edit_link = "main",
    ),
    pages = [
        "Home" => "index.md",
        "Background" => "background.md",
        "Manual" => [
            "Events and scheduling" => "manual/events.md",
            "Activities" => "manual/activities.md",
            "Processes" => "manual/processes.md",
            "Messages" => "manual/messages.md",
            "Resources" => "manual/resources.md",
            "Statistics and plotting" => "manual/statistics.md",
            "Continuous models" => "manual/continuous.md",
            "Running a simulation" => "manual/running.md",
        ],
        "How it works" => "how-it-works.md",
        "Examples" => "examples.md",
        "API reference" => "api.md",
        "Internals" => "internals.md",
    ],
    # Internal docstrings that aren't in the pages yet don't stop the build
    checkdocs = :exports,
)

deploydocs(
    repo = "github.com/mdouglaswilliams/EventLoom.jl.git",
    devbranch = "main",
    push_preview = false,
)
