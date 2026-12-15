const _PARKED_TECHNIQUES = [
    "03","04","07","10","11","12","13","15","18","20","22","23","24","26",
    "28","30","31","32","33","34","36","37","39","40","41",
]
const _REFINEMENT_DIMENSIONS = Dict(
    "05"=>[2,3,4,6,8,10,12,16,24,32,48,64,65,96,128,129],
    "06"=>[2,3,4,6,8,10,12,16,24,32,48,64,65,96,128,129],
    "08"=>[2,3,4,6,8,10,12,16,24,32,48,64,96,128],
    "09"=>[2,3,4,8,16,32,64,96,128],
    "14"=>collect(2:16), "16"=>collect(3:12), "19"=>collect(2:10),
    "21"=>[6,7,8,9,10,11,12,16,24,32,48,64],
    "35"=>[2,3,4,6,8,12,16,24,32,48,64],
    "38"=>[2,3,4,6,8,10,12,16,24,32,48,64,65,96,128,129],
    "K5"=>[16,24,32], "K6"=>[2,3,4,5,6,7,8,9,10,11,12,16,24,32,48,63,64,65,66,96,127,128,129,130,131],
    "E3"=>[3], "29"=>[2,3,4,5,6,7,8,12,16,24,32,63,64,65,66,96,127,128])
const _COLD_PRIORITY = Set(["01","05","06","08","09","14","16","17","19",
    "21","35","38","C3","E3"])

_refinement_directory(output,id,n) =
    joinpath(abspath(output),"benchmark","_refinement",id,string(n))

function _refinement_archives(output,id)
    root=dirname(_refinement_directory(output,id,0))
    isdir(root) ? filter(path->isfile(joinpath(path,"campaign.toml")),readdir(root;join=true)) : String[]
end

function _refinement_config(row,n;primary=nothing)
    config=technique_bench_config(row)
    grid=config["grid"]
    grid["dimension"]=[n]
    if row["id"]=="29"
        grid["strategy"]=["cpu_packed","gpu_host_owned","gpu_complete","gpu_complete_pinned"]
        grid["signature"]=["positive","mixed","degenerate"]
        grid["family"]=["higher_rank","low_rank_high_grade"]
        if n in (8,65)
            push!(get!(config,"case_constraints",Any[]),Dict(
                "when"=>Dict("strategy"=>"gpu_host_owned","family"=>"higher_rank"),
                "require"=>Dict("signature"=>["positive","degenerate"])))
        end
        config["limits"]["max_cases"]=prod(length,values(grid))
        return config
    end
    if row["id"]=="E3"
        # Full-support cases in an older archive retain their original
        # identities. Only the missing routes are added for that support.
        grid["operand_pattern"]=["axis","staggered"]
        missing_routes=isnothing(primary) ? String[] :
            setdiff(grid["scenario"],primary["grid"]["scenario"])
        if !isempty(missing_routes)
            pushfirst!(grid["operand_pattern"],"full")
            push!(config["case_constraints"],Dict("when"=>Dict("operand_pattern"=>"full"),
                "require"=>Dict("scenario"=>missing_routes)))
        end
        config["limits"]["max_cases"]=prod(length,values(grid))
        return config
    end
    grid["seed"]=[20261215,20261216,20261217]
    haskey(grid,"horizon") && (grid["horizon"]=filter(h->h<=32,grid["horizon"]))
    if row["id"]=="38"
        grid["horizon"]=[1,8]
        grid["support"]=intersect(grid["support"],[4,16])
        grid["rotation_count"]=intersect(grid["rotation_count"],[2,8])
    elseif row["id"]=="K5"
        grid["corpus"]=["localized"]
        grid["scenario"]=filter(s->!occursin('D',s),grid["scenario"])
    elseif row["id"]=="K6"
        grid["signature"]=["positive","mixed","degenerate"]
        if n<6
            grid["support"]=[min(binomial(n,2),4)]
            grid["query_count"]=filter(q->q<=2^n,grid["query_count"])
            n==4 && push!(grid["signature"],"pga")
            n==5 && push!(grid["signature"],"cga")
            n<4 && filter!(!=("degenerate"),grid["signature"])
        end
        config["case_constraints"][1]["require"]["dimension"]=collect(2:12)
    end
    config["limits"]["samples"]=max(15,config["limits"]["samples"])
    config["limits"]["max_cases"]=max(1,prod(length,values(grid)))
    config
end

function _wave_config(row,archive)
    isfile(joinpath(archive,"campaign.toml")) ? _technique_archive_config(archive) :
        technique_bench_config(row)
end

function _archived_case_costs(archive,by_dimension)
    costs=Dict{Int,Float64}()
    isdir(joinpath(archive,"cases")) || return costs
    for (n,cases) in by_dimension
        seconds=Float64[]
        for case in cases
            directory=joinpath(archive,"cases",case_id(case))
            marker=joinpath(directory,"completion.toml")
            verdict=joinpath(directory,"verdict.toml")
            isfile(marker) && isfile(verdict) || continue
            estimate=try
                get(TOML.parsefile(verdict),"case_elapsed_seconds",0)
            catch exception
                exception isa InterruptException && rethrow()
                0
            end
            estimate isa Real && isfinite(estimate) && estimate>0 && push!(seconds,estimate)
            length(seconds)>=7 && break
        end
        isempty(seconds) || (costs[n]=median(seconds))
    end
    costs
end

function _wave_jobs(rows,output)
    jobs=Dict{Int,Vector{NamedTuple}}()
    for row in rows
        id=row["id"]
        archive=joinpath(output,"benchmark",id)
        config=try
            _wave_config(row,archive)
        catch exception
            exception isa InterruptException && rethrow()
            @warn "Archived route cannot be resumed" id reason=failure_message(exception)
            continue
        end
        original=Dict{Int,Vector{Dict{String,Any}}}()
        for case in expand_cases(config)
            push!(get!(original,get(case,"dimension",0),Dict{String,Any}[]),case)
        end
        costs=_archived_case_costs(archive,original)
        extra_dimensions=get(_REFINEMENT_DIMENSIONS,id,Int[])
        resumed_dimensions=[parse(Int,basename(path)) for path in _refinement_archives(output,id)
            if tryparse(Int,basename(path))!==nothing]
        for (refinement,dimensions) in ((false,keys(original)),(true,union(extra_dimensions,resumed_dimensions)))
            for n in dimensions
                directory=refinement ? _refinement_directory(output,id,n) : archive
                selected=refinement ? (isfile(joinpath(directory,"campaign.toml")) ?
                    _technique_archive_config(directory) : _refinement_config(row,n;primary=config)) : config
                cases=refinement ? expand_cases(selected) : original[n]
                isempty(cases) && continue
                nearest=isempty(costs) ? nothing : argmin(d->abs(n-d),sort!(collect(keys(costs))))
                work=isnothing(nearest) ? sum(0.25+0.002*get(c,"horizon",1) for c in cases) :
                    length(cases)*costs[nearest]
                push!(get!(jobs,n,NamedTuple[]),(;id,n,archive=directory,refinement,config=selected,work))
            end
        end
    end
    jobs
end

function _wave_complete(job;cpp=false)
    isfile(joinpath(job.archive,"campaign.toml")) || return false
    status=try
        resumable_status(job.config,job.archive)
    catch exception
        exception isa InterruptException && rethrow()
        return false
    end
    unresolved=Set(status["pending_ids"])
    all(c->get(c,"dimension",0)!=job.n || case_id(c) ∉ unresolved,expand_cases(job.config)) ||
        return false
    !cpp || all(_cpp_reference_shard_finished(s,job.archive,job.id)
        for s in _cpp_reference_shards(job.config) if only(s.config["grid"]["dimension"])==job.n)
end

function _cpp_reference_shard_finished(shard,archive,id)
    output=joinpath(_cpp_reference_root(archive,id),shard.name)
    !isnothing(_cpp_reference_limit(output,shard.config)) ||
        _completed_technique_archive(shard.config,output)
end

function _progressive_refresh(output)
    _refresh_article_before_resume(output;refresh=(path;ids)->refresh_technique_article(path;
        ids,exclude_ids=_PARKED_TECHNIQUES,progressive=true))
end

function _cold_process_sample(group,output,row,job,config,case,baseline)
    mktempdir() do directory
        input=joinpath(directory,"case.toml")
        settings=joinpath(directory,"config.toml")
        result=joinpath(directory,"times.toml")
        write_toml(input,case)
        write_toml(settings,config)
        code="""
        using GaramonBench, TOML, Random
        adapter_path,input,settings,result,mode=ARGS
        c=TOML.parsefile(input)
        GaramonBench.include_technique_adapter(adapter_path,TOML.parsefile(settings))
        Base.invokelatest() do
            a=GaramonBench.ADAPTERS[c["adapter"]]
            started=time_ns()
            f=a.generate(c,dirname(input),Xoshiro(c["seed"]))
            build_started=time_ns()
            built=a.build(f,c,dirname(input))
            built_at=time_ns()
            s=a.prepare(built,c,dirname(input))
            b=nothing
            try
                if mode=="baseline"
                    b=a.baseline_prepare(s)
                    ready=time_ns()
                    y=a.baseline_execute(b)
                    done=time_ns()
                    check=isnothing(a.baseline_oracle) ? a.oracle : a.baseline_oracle
                else
                    ready=time_ns()
                    y=a.execute(s)
                    done=time_ns()
                    check=a.oracle
                end
                check(s,y)===true || error("cold output rejected by oracle")
                GaramonBench.write_toml(result,Dict("setup_ns"=>ready-started,
                    "build_ns"=>built_at-build_started,"first_call_ns"=>done-ready))
            finally
                isnothing(b) || a.baseline_cleanup(b)
                a.cleanup(s)
            end
        end
        """
        julia=joinpath(Sys.BINDIR,Base.julia_exename())
        timeout=Sys.which("timeout")
        isnothing(timeout) && error("timeout is required for bounded fresh-process probes")
        seconds=get(config["limits"],"case_seconds",120)
        project=group.project
        adapter=joinpath(dirname(@__DIR__),row["adapter"])
        mode=baseline ? "baseline" : "candidate"
        command=`$timeout --kill-after=5s $seconds $julia --startup-file=no --threads=$(group.threads),0 --project=$project -e $code $adapter $input $settings $result $mode`
        command=addenv(command,"OPENBLAS_NUM_THREADS"=>"1","OMP_NUM_THREADS"=>"1")
        started=time_ns()
        run_result=_run_native_stage(command,output,:cold,job.id;terminal=devnull)
        elapsed=time_ns()-started
        run_result.termsignal in (2,15) && throw(InterruptException())
        run_result.exitcode==0 && isfile(result) ||
            error("fresh-process probe failed: "*run_result.logfile)
        merge(TOML.parsefile(result),Dict("process_ns"=>elapsed))
    end
end

function _cold_wave(group,output,row,job)
    wrote=false
    cases=filter(c->get(c,"dimension",0)==job.n,expand_cases(job.config))
    profiles=Dict{Tuple,Any}()
    for case in sort!(cases;by=c->get(c,"horizon",1))
        signature=get(case,"signature","")
        key=job.id in ("15","C3","E3","K6","29") ?
            (Tuple(get(case,k,"") for k in ("scenario","precision","operand_pattern","product_kind"))...,
                job.id=="29" ? case["strategy"] : "",
                signature in ("pga","cga") ? signature : "") : ()
        get!(profiles,key,case)
    end
    for case in sort!(collect(values(profiles));by=case_id)
        id=case_id(case)
        record=joinpath(output,"cold",job.id,id*".toml")
        previous=isfile(record) ? TOML.parsefile(record) : nothing
        comparison=job.id in ("C3","E3","K6")
        !isnothing(previous) && (!comparison || get(previous,"direct_reference",false)) && continue
        try
            direct_path=joinpath(output,"cold-reference",id*".toml")
            candidates=isnothing(previous) && isfile(direct_path) ?
                TOML.parsefile(direct_path)["samples"] : isnothing(previous) ?
                [_cold_process_sample(group,output,row,job,job.config,case,false) for _ in 1:3] :
                previous["candidate"]
            baselines=if comparison
                direct=copy(case)
                direct["scenario"]=job.id=="K6" ? "direct" : "garamon_direct"
                get(direct,"operand_pattern","")=="full" && delete!(direct,"operand_pattern")
                path=joinpath(output,"cold-reference",case_id(direct)*".toml")
                if isfile(path)
                    TOML.parsefile(path)["samples"]
                else
                    samples=case==direct ? candidates :
                        [_cold_process_sample(group,output,row,job,job.config,direct,false) for _ in 1:3]
                    mkpath(dirname(path))
                    _resume_write(path,Dict("samples"=>samples))
                    samples
                end
            else
                [_cold_process_sample(group,output,row,job,job.config,case,true) for _ in 1:3]
            end
            mkpath(dirname(record))
            _resume_write(record,Dict("technique"=>job.id,"case"=>case,
                "candidate"=>candidates,"baseline"=>baselines,"direct_reference"=>comparison))
            wrote=true
        catch exception
            exception isa InterruptException && rethrow()
            @warn "Cold probe incomplete" technique=job.id dimension=job.n reason=failure_message(exception)
        end
    end
    wrote
end

function _cold_matched_warm(root,id,case)
    output=dirname(root)
    cid=case_id(case)
    for archive in [joinpath(output,"benchmark",id); _refinement_archives(output,id)]
        directory=joinpath(archive,"cases",cid)
        isfile(joinpath(directory,"completion.toml")) || continue
        manifest=TOML.parsefile(joinpath(archive,"campaign.toml"))
        config=TOML.parsefile(joinpath(archive,"configuration.toml"))
        _resume_verify_case(directory,case,manifest["run_signature"],
            config["limits"]["samples"];backend="benchmarktools")
        return median(_bench_warm_times(joinpath(directory,"samples.csv")))
    end
    nothing
end

function _write_cold_article_summary(directory,root;exclude_ids=_PARKED_TECHNIQUES)
    isdir(root) || return
    records=[TOML.parsefile(joinpath(path,file)) for (path,_,files) in walkdir(root)
        for file in files if endswith(file,".toml")]
    filter!(record->record["technique"] ∉ exclude_ids,records)
    isempty(records) && return
    order=sort!(records;by=r->(r["case"]["dimension"],r["technique"],case_id(r["case"])))
    open(joinpath(directory,"article_cold_summary.tex"),"w") do io
        println(io,raw"\paragraph{Fresh-process checks.} Three new Julia processes per route and reference. End-to-end time includes process startup, package loading, setup, the first call, and oracle verification. Native routes include their adapter initialization. These are separate from steady-state ratios.")
        println(io,raw"\small\begin{longtable}{p{.28\linewidth}rrrrrrr}\toprule Route and scenario & $n$ & Cold s & Ref. s & Setup ms & Build ms & First ms & Warm ms \\ \midrule\endhead")
        for r in order
            c=r["case"]
            scenario=join(filter(!isempty,[get(c,k,"") for k in
                ("scenario","precision","operand_pattern","product_kind","signature","strategy")])," / ")
            label=replace(scenario,"_"=>raw"\_")
            value(key,field,scale)=round(median(getindex.(r[key],field))/scale;sigdigits=3)
            warm=try
                _cold_matched_warm(root,r["technique"],c)
            catch exception
                exception isa InterruptException && rethrow()
                @warn "Could not pair cold probe with a verified warm case" reason=failure_message(exception)
                nothing
            end
            println(io,r["technique"]," ",label," & ",c["dimension"]," & ",
                value("candidate","process_ns",1e9)," & ",value("baseline","process_ns",1e9),
                " & ",value("candidate","setup_ns",1e6),
                " & ",all(t->haskey(t,"build_ns"),r["candidate"]) ?
                    value("candidate","build_ns",1e6) : "--",
                " & ",value("candidate","first_call_ns",1e6),
                " & ",isnothing(warm) ? "--" : round(warm/1e6;sigdigits=3),raw" \\ ")
        end
        println(io,raw"\bottomrule\end{longtable}")
    end
end

function _refinement_midpoints(row,output)
    id=row["id"]
    profiles=Dict{String,Dict{Int,Vector{Float64}}}()
    parameters_by_profile=Dict{String,Any}()
    for archive in _refinement_archives(output,id)
        config=_technique_archive_config(archive)
        samples,parameters=_technique_report_rows(row,config,archive)
        for sample in samples
            case=copy(parameters[sample.case_id])
            delete!(case,"dimension")
            delete!(case,"seed")
            isfinite(sample.time_ratio) && sample.time_ratio>0 || continue
            key=case_id(case)
            parameters_by_profile[key]=case
            profile=get!(profiles,key,Dict{Int,Vector{Float64}}())
            push!(get!(profile,sample.dimension,Float64[]),sample.time_ratio)
        end
    end
    changes=Dict{String,Any}[]
    for (key,profile) in profiles
        dims=sort!([n for n in keys(profile) if length(profile[n])>=3])
        for (lo,hi) in zip(dims,Iterators.drop(dims,1))
            a,b=median(profile[lo]),median(profile[hi])
            max(a,b)>=2*min(a,b) || continue
            push!(changes,Dict("dimensions"=>[lo,hi],"warm_ratios"=>[a,b],
                "observations"=>[length(profile[lo]),length(profile[hi])],
                "parameters"=>parameters_by_profile[key]))
        end
    end
    if !isempty(changes)
        path=joinpath(output,"dimension-changes",id*".toml")
        mkpath(dirname(path))
        sort!(changes;by=r->(Tuple(r["dimensions"]),case_id(r["parameters"])))
        _resume_write(path,Dict("changes"=>changes))
    end
    _crossing_midpoints(values(profiles))
end

function _crossing_midpoints(profiles)
    result=Set{Int}()
    for profile in profiles
        dimensions=sort!(collect(keys(profile)))
        for (lo,hi) in zip(dimensions,Iterators.drop(dimensions,1))
            min(length(profile[lo]),length(profile[hi]))>=3 || continue
            a,b=median(profile[lo]),median(profile[hi])
            crosses_reference=min(a,b)<0.95 && max(a,b)>1.05
            abrupt_change=max(a,b)>=2*min(a,b)
            crosses_reference || abrupt_change || continue
            if hi-lo>1
                push!(result,(lo+hi)÷2)
            else
                for n in (lo-1,hi+1)
                    first(dimensions)<=n<=last(dimensions) && !haskey(profile,n) &&
                        push!(result,n)
                end
            end
        end
    end
    sort!(collect(result))
end

"""Publish evidence at every dimension and refine observed changes on matched scenarios."""
function run_progressive_technique_campaign(output;gpu=:auto,show_progress=true)
    groups=technique_launch_plan(;exclude_ids=_PARKED_TECHNIQUES,gpu)
    routes=Dict(id=>merge(group,(ids=[id],)) for group in groups for id in group.ids)
    rows=Dict(row["id"]=>row for row in technique_smoke_plan()
        if row["status"]=="runnable" && haskey(routes,row["id"]))
    destination=_prepare_bench_output(output)
    _resume_lock(destination) do
        _progressive_refresh(destination)
        try
            println("External-library preflight: ",run_external_ga_preflight(destination))
        catch exception
            exception isa InterruptException && rethrow()
            @warn "External-library preflight could not write a report; continuing" reason=failure_message(exception)
        end
        julia=joinpath(Sys.BINDIR,Base.julia_exename())
        unavailable=Set{String}()
        for project in unique(g.project for g in groups)
            command=`$julia --startup-file=no --threads=1,0 --project=$project -e "using Pkg; Pkg.instantiate()"`
            if !success(run(ignorestatus(command)))
                project==dirname(@__DIR__) && error("Could not instantiate CPU project")
                push!(unavailable,project)
            end
        end
        for group in groups
            group.environment=="gpu" || continue
            command=`$julia --startup-file=no --threads=1,0 --project=$(group.project) -e "using CUDA; exit(CUDA.functional() ? 0 : 2)"`
            group.project in unavailable || success(run(ignorestatus(command))) ||
                push!(unavailable,group.project)
            gpu==:required && group.project in unavailable && error("GPU required but unavailable")
        end
        filter!(p->routes[p.first].project ∉ unavailable,rows)
        jobs=_wave_jobs(values(rows),destination)
        preflight=Set{String}()
        blocked=Set{String}()
        attempted=Set{Tuple{String,Int,Bool}}()
        journal=joinpath(destination,"dimension-progress.toml")
        records=Dict{String,Any}[]
        save(status)=_resume_write(journal,Dict("status"=>status,"jobs"=>records,
            "unavailable_projects"=>sort!(collect(unavailable))))
        save("running")
        try
            mktempdir(;prefix="garamon-progressive-cpp-") do cache
                deferred_cold=NamedTuple[]
                while !isempty(jobs)
                    n=minimum(keys(jobs))
                    wave=pop!(jobs,n)
                    println("Dimension ",n," · ",length(wave)," planned route slices")
                    sort!(wave;by=j->(j.work,j.refinement,j.id))
                    cold_jobs=NamedTuple[]
                    last_refresh=0.0
                    changed=false
                    for job in wave
                        id=job.id
                        key=(id,n,job.refinement)
                        key in attempted && continue
                        push!(attempted,key)
                        row,group=rows[id],routes[id]
                        id in blocked && continue
                        status="validated"
                        try
                            if !_wave_complete(job;cpp=true)
                                if id ∉ preflight
                                    cmd=_technique_launch_command(group,destination,:preflight,false,0,true)
                                    check=_run_native_stage_resumable(cmd,destination,:preflight,id)
                                    if check.exitcode!=0 || check.stage_skipped
                                        push!(blocked,id)
                                        error("preflight failed: "*check.logfile)
                                    end
                                    push!(preflight,id)
                                end
                                cmd=_technique_launch_command(group,destination,:benchmark,
                                    show_progress,0,true;cpp_cache=cache,dimension=n,job.refinement)
                                changed=true
                                result=_run_native_stage_resumable(cmd,destination,:benchmark,id;
                                    directory=job.archive)
                                result.exitcode==0 && !result.stage_skipped ||
                                    error("benchmark slice incomplete: "*result.logfile)
                                _wave_complete(job) || error("slice has pending cases")
                                if time()-last_refresh>=300
                                    _progressive_refresh(destination)
                                    last_refresh=time()
                                end
                            end
                            if id=="E3" || id=="K6" && n in (4,5,6,12,64,129,130) ||
                               id=="29" && n in (2,3,8,65) ||
                               id in _COLD_PRIORITY && !job.refinement &&
                               n in (2,3,4,8,16,32,64,128)
                                push!(cold_jobs,job)
                            end
                        catch exception
                            exception isa InterruptException && rethrow()
                            status=failure_message(exception)
                            @warn "Dimension slice incomplete; continuing" id dimension=n reason=status
                        end
                        push!(records,Dict("id"=>id,"dimension"=>n,"refinement"=>job.refinement,
                            "status"=>status))
                        save("running")
                    end
                    changed && _progressive_refresh(destination)
                    cold_changed=false
                    append!(deferred_cold,cold_jobs)
                    if n>=4 || isempty(jobs)
                        for job in deferred_cold
                            cold_changed|=_cold_wave(routes[job.id],destination,rows[job.id],job)
                        end
                        empty!(deferred_cold)
                    end
                    cold_changed && _progressive_refresh(destination)
                    for id in unique(job.id for job in wave if job.refinement)
                        row=rows[id]
                        midpoints=try
                            _refinement_midpoints(row,destination)
                        catch exception
                            exception isa InterruptException && rethrow()
                            @warn "Could not derive intermediate dimensions" id reason=failure_message(exception)
                            Int[]
                        end
                        for next in midpoints
                            (id,next,true) in attempted && continue
                            pending=get!(jobs,next,NamedTuple[])
                            any(j->j.id==id && j.refinement,pending) && continue
                            config=_refinement_config(row,next)
                            cases=expand_cases(config)
                            isempty(cases) && continue
                            println("Refining ",id," at dimension ",next)
                            archive=_refinement_directory(destination,id,next)
                            push!(pending,(;id,n=next,archive,refinement=true,config,
                                work=sum(0.25+0.002*get(c,"horizon",1) for c in cases)))
                        end
                    end
                end
            end
            save(all(r->r["status"]=="validated",records) && isempty(blocked) ?
                "complete" : "complete_with_incomplete_slices")
        catch exception
            save(exception isa InterruptException ? "interrupted" : "failed")
            rethrow()
        end
        journal
    end
end
