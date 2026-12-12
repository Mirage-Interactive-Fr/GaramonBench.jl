"""Pinned sources for contract-qualified comparisons with other GA libraries.

An artifact supplies an immutable source tree. It does not certify that the
library builds, implements a particular operation, or matches an existing
GaramonBench comparison group.
"""
const EXTERNAL_GA_SOURCES = (
    (name="gatl", artifact="ga_gatl",
     revision="1f487a70f9c0d29528b7edccf441092bdd2d34f0",
     directory="gatl-1f487a70f9c0d29528b7edccf441092bdd2d34f0",
     marker="cpp/include/gatl/ga3e.hpp", proposed_contract="generic_euclidean"),
    (name="versor", artifact="ga_versor",
     revision="8262fce98c99ea6d9f0984d2ac17cde9fe5d0519",
     directory="versor-8262fce98c99ea6d9f0984d2ac17cde9fe5d0519",
     marker="include/vsr/vsr.h", proposed_contract="generic_euclidean"),
    (name="gal", artifact="ga_gal",
     revision="e859994aeb826acaf912b3efe5813582b0648291",
     directory="gal-e859994aeb826acaf912b3efe5813582b0648291",
     marker="public/gal/geometric_algebra.hpp", proposed_contract="generic_euclidean"),
    (name="klein", artifact="ga_klein",
     revision="21823fc90d191c68a4f31e0b233c58ea28ca3d5a",
     directory="klein-21823fc90d191c68a4f31e0b233c58ea28ca3d5a",
     marker="public/klein/line.hpp", proposed_contract="pga3_specialized"),
    (name="gafro", artifact="ga_gafro",
     revision="5a8a5ec2cfd0d80b74017565f50824b9571a7e69",
     directory="gafro-5a8a5ec2cfd0d80b74017565f50824b9571a7e69",
     marker="src/gafro/gafro.hpp", proposed_contract="robotics_cga_specialized"),
    (name="grassmann_jl", artifact="ga_grassmann_jl",
     revision="4f79a7fdb2d569bf6c13751fad3c078b6c135283",
     directory="Grassmann.jl-4f79a7fdb2d569bf6c13751fad3c078b6c135283",
     marker="Project.toml", proposed_contract="generic_euclidean"),
)

function _external_ga_spec(name::AbstractString)
    selected=filter(spec->spec.name==lowercase(name),EXTERNAL_GA_SOURCES)
    length(selected)==1 || throw(ArgumentError("unknown external GA source: $name"))
    only(selected)
end

"""List source provenance and local artifact availability without downloading."""
function external_ga_candidates()
    [begin
        hash=Pkg.Artifacts.artifact_hash(spec.artifact,CPP_ARTIFACT_TOML)
        isnothing(hash) && error("external GA artifact entry missing: "*spec.artifact)
        Dict{String,Any}(
            "name"=>spec.name,"artifact"=>spec.artifact,
            "revision"=>spec.revision,"git_tree_sha1"=>string(hash),
            "proposed_contract"=>spec.proposed_contract,
            "status"=>spec.name in ("gal", "versor", "klein") ?
                "ega3_vector_product_adapter_oracle_qualified" :
                "source_only_adapter_and_oracle_not_qualified",
            "installed"=>isfile(joinpath(Pkg.Artifacts.artifact_path(hash),
                spec.directory,spec.marker)))
    end for spec in EXTERNAL_GA_SOURCES]
end

"""Install one pinned source tree on demand; return its verified root path."""
function ensure_external_ga_source(name::AbstractString)
    spec=_external_ga_spec(name)
    artifact=Pkg.Artifacts.ensure_artifact_installed(spec.artifact,
        CPP_ARTIFACT_TOML;pkg_server_eligible=false)
    root=joinpath(artifact,spec.directory)
    isfile(joinpath(root,spec.marker)) ||
        error("external GA artifact lacks its expected source marker: "*spec.name)
    root
end

const _EXTERNAL_GA_NATIVE_ROUTES = ("gal", "versor", "klein", "garamon_cpp")

function _external_ga_preflight_case(route)
    row=only(filter(r->r["id"]=="E3",technique_smoke_plan()))
    config=technique_smoke_config(row)
    case=merge(row["case"],Dict("scenario"=>route))
    include_technique_adapter(joinpath(dirname(@__DIR__),row["adapter"]),config)
    verdict=Base.invokelatest(run_case_preflight,ADAPTERS[case["adapter"]],case,config["limits"])
    evidence=verdict["preflight_evidence"]
    println(route,": ",evidence["precision"]," EGA3 product validated at masks ",
        join(evidence["output_masks"],", "))
end

"""Install and verify every pinned external GA source. On supported targets,
build each scheduled native adapter and check one EGA3 Float32 case without
collecting timings. Write independent source and native statuses.
"""
function run_external_ga_preflight(output)
    output=abspath(output)
    report=joinpath(output,"preflight","external-ga.toml")
    mkpath(dirname(report))
    sources=Dict{String,Any}()
    native=Dict{String,Any}()
    save(status)=_resume_write(report,Dict("status"=>status,
        "updated_utc"=>string(now(UTC)),"sources"=>sources,"native"=>native))
    save("running")
    specs=[EXTERNAL_GA_SOURCES...,
        (name="garamon_cpp",artifact=CPP_ARTIFACT_NAME,revision=CPP_SOURCE_REVISION)]
    for spec in specs
        name=spec.name
        result=Dict{String,Any}("artifact"=>spec.artifact,"revision"=>spec.revision)
        try
            hash=Pkg.Artifacts.artifact_hash(spec.artifact,CPP_ARTIFACT_TOML)
            isnothing(hash) && error("missing artifact pin: "*spec.artifact)
            result["git_tree_sha1"]=string(hash)
            name=="garamon_cpp" ? ensure_cpp_source() : ensure_external_ga_source(name)
            Pkg.Artifacts.verify_artifact(hash;honor_overrides=true) ||
                error("installed artifact differs from its pinned tree: "*spec.artifact)
            result["status"]="verified"
            println("External GA artifact verified: ",name)
        catch exception
            exception isa InterruptException && rethrow()
            result["status"]="failed"
            result["reason"]=failure_message(exception)
            @warn "External GA artifact check failed" library=name reason=result["reason"]
        end
        sources[name]=result
        save("running")
    end
    for spec in specs
        spec.name in _EXTERNAL_GA_NATIVE_ROUTES && continue
        native[spec.name]=Dict("status"=>"source_only")
    end
    julia=joinpath(Sys.BINDIR,Base.julia_exename())
    project=dirname(@__DIR__)
    timeout=Sys.which("timeout")
    for route in _EXTERNAL_GA_NATIVE_ROUTES
        if sources[route]["status"]!="verified"
            native[route]=Dict("status"=>"artifact_unavailable")
            continue
        end
        if route=="klein" && !(Sys.ARCH in (:x86_64,:i686))
            native[route]=Dict("status"=>"unsupported_architecture",
                "reason"=>"Klein's adapter requires x86 SSE4.1")
            continue
        end
        command=`$julia --startup-file=no --threads=1,0 --project=$project -e "using GaramonBench; GaramonBench._external_ga_preflight_case(only(ARGS))" $route`
        isnothing(timeout) || (command=`$timeout --kill-after=5s 120s $command`)
        command=addenv(command,"GARAMON_CPP_ROOT"=>nothing,"GARAMON_CPP_REVISION"=>nothing,
            "OPENBLAS_NUM_THREADS"=>"1","OMP_NUM_THREADS"=>"1")
        try
            result=_run_native_stage(command,output,:external_preflight,route;terminal=devnull)
            result.termsignal in (2,15) && throw(InterruptException())
            passed=result.exitcode==0 && result.termsignal==0
            native[route]=Dict{String,Any}("status"=>passed ? "oracle_passed" : "failed",
                "log"=>result.logfile,"exit_code"=>result.exitcode,"signal"=>result.termsignal)
            if passed
                println("External GA adapter validated: ",route)
            else
                @warn "External GA native preflight failed" library=route log=result.logfile
            end
        catch exception
            exception isa InterruptException && rethrow()
            native[route]=Dict("status"=>"failed","reason"=>failure_message(exception))
            @warn "External GA native preflight could not run" library=route reason=native[route]["reason"]
        end
        save("running")
    end
    verified=all(r->r["status"]=="verified",values(sources))
    ready=all(r->r["status"] in ("oracle_passed","source_only"),values(native))
    save(verified && ready ? "passed" : "incomplete")
    report
end
