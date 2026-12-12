function _external_article_dirs(archive::AbstractString,condition::AbstractString)
    signature=TOML.parsefile(joinpath(archive,"campaign.toml"))["run_signature"]
    archive_id=first(bytes2hex(sha256(abspath(archive))),12)
    figure_dir=_article_plotsdir("garamonbench","external-ga-vectors",
        condition,first(signature,12),archive_id)
    paper_dir=_article_papersdir("garamonbench","external-ga-vectors",
        condition,first(signature,12),archive_id)
    figure_dir,paper_dir,signature
end
function _prepare_bench_output(output::AbstractString; fallback_root=joinpath(
        dirname(@__DIR__),"data","garamonbench","output-fallback"))
    destination=abspath(expanduser(output))
    function writable(path)
        mkpath(path)
        mktemp(path) do _,io
            write(io,"output admission")
        end
        path
    end
    try
        return writable(destination)
    catch exception
        permission_denied=(exception isa Base.IOError &&
            exception.code in (Base.UV_EACCES,Base.UV_EROFS)) ||
            (exception isa SystemError && exception.errnum in (Base.Libc.EACCES,Base.Libc.EROFS))
        permission_denied || rethrow()
        # Existing archives must never be silently replaced by a fresh run.
        populated=try
            isdir(destination) && !isempty(readdir(destination))
        catch
            true
        end
        populated && throw(ArgumentError("Benchmark output is not writable: "*destination*
            ". Restore write access to this existing directory to resume its campaign."))
        digest=first(bytes2hex(sha256(destination)),12)
        fallback=joinpath(abspath(expanduser(fallback_root)),basename(destination)*"-"*digest)
        try
            writable(fallback)
        catch
            throw(ArgumentError("Neither benchmark output nor fallback is writable. "*
                "Pass output=joinpath(homedir(), \"garamonbench\", \"run-001\")."))
        end
        @warn "Requested output is not writable; using a deterministic DrWatson data directory. Repeat the same call to resume." requested=destination output=fallback
        return fallback
    end
end

function _sync_qualified_external_figure(figure::AbstractString,
    condition::AbstractString,completed::Integer,expected::Integer)
    qualified=joinpath(dirname(figure),"qualified_ega3_vector_libraries.pdf")
    if condition=="isolated" && completed==expected
        cp(figure,qualified;force=true)
    elseif isfile(qualified)
        rm(qualified)
    end
    qualified
end

function _refresh_external_article(archive::AbstractString,condition::AbstractString)
    root=dirname(@__DIR__)
    benchmark=load_config(joinpath(root,"config","external_ga_vector_bench.toml"))
    benchmark["campaign"]["condition"]=condition
    figure_dir,paper_dir,_=_external_article_dirs(archive,condition)
    source=joinpath(root,"papers","Garamon_research_article_2026-09-27_en.tex")
    rows=_bench_completed_rows(benchmark,archive)
    figure=joinpath(figure_dir,"ega3_vector_libraries.pdf")
    isempty(rows) || _render_bench_plot(rows,figure)
    expected=length(benchmark["grid"]["strategy"])
    _sync_qualified_external_figure(figure,condition,length(rows),expected)
    pdf=_compile_bench_article(source,figure_dir,paper_dir;
        publish_canonical=condition=="isolated")
    println("Article updated: ",length(rows),"/",expected," validated routes; ",pdf)
    pdf
end

function _verified_bench_report(destination::AbstractString;check_source::Bool=true)
    path=joinpath(destination,"report.toml")
    isfile(path) || error("benchmark report is missing; cleanup requires a completed article")
    report=TOML.parsefile(path)
    for (name,digest) in (("summary_csv","summary_sha256"),
        ("figure_pdf","figure_sha256"),("article_pdf","article_sha256"))
        artifact=report[name]
        isfile(artifact) && _resume_sha(artifact)==report[digest] ||
            error("benchmark artifact is missing or changed: "*name)
    end
    source=joinpath(dirname(@__DIR__),"papers",
        "Garamon_research_article_2026-09-27_en.tex")
    if check_source
        _resume_sha(source)==report["article_source_sha256"] ||
            error("article source changed after the completed PDF")
    end
    report
end

function _compact_bench_result(destination,report)
    rows=_report_rows(report["summary_csv"])
    medians=Dict(row["library"]=>parse(Float64,row["median_ns"])
        for row in rows)
    (;output=destination,preflight=nothing,benchmark=nothing,
        summary_csv=report["summary_csv"],figure_pdf=report["figure_pdf"],
        article_pdf=report["article_pdf"],medians_ns=medians)
end

"""Copy only a complete isolated paper table into DrWatson's processed data.
The raw campaign remains in data/garamonbench and stays outside Git.
"""
function _publish_qualified_article_data(destination,report;
        processed_root=DrWatson.datadir("processed","garamonbench"))
    benchmark=joinpath(destination,"benchmark")
    configuration=TOML.parsefile(joinpath(benchmark,"configuration.toml"))
    configuration["campaign"]["condition"]=="isolated" || return nothing
    manifest=TOML.parsefile(joinpath(benchmark,"campaign.toml"))
    manifest["status"]=="complete" &&
        manifest["run_signature"]==report["run_signature"] ||
        error("qualified article table requires a complete matching campaign")
    rows=_report_rows(report["summary_csv"])
    expected=Set(configuration["grid"]["strategy"])
    Set(row["library"] for row in rows)==expected && length(rows)==length(expected) &&
        all(row["condition"]=="isolated" for row in rows) ||
        error("qualified article table has missing or duplicate routes")
    signature=report["run_signature"]
    archive_id=first(bytes2hex(sha256(abspath(destination))),12)
    directory=joinpath(processed_root,"external-ga-vectors",first(signature,12),archive_id)
    mkpath(directory)
    source=report["summary_csv"]
    target=joinpath(directory,"summary.csv")
    if isfile(target)
        _resume_sha(target)==report["summary_sha256"] ||
            error("processed article table differs from the qualified campaign")
    else
        cp(source,target)
    end
    _resume_write(joinpath(directory,"provenance.toml"),Dict(
        "schema_version"=>1,"qualification"=>"complete_isolated_oracle_passed",
        "run_signature"=>signature,"summary_sha256"=>report["summary_sha256"],
        "article_source_sha256"=>report["article_source_sha256"],
        "figure_sha256"=>report["figure_sha256"],
        "article_sha256"=>report["article_sha256"],
        "library_count"=>length(rows)))
    target
end

"""
    cleanup_bench_data(output; mode=:keep)

`:keep` retains all data (the default). `:temporary` clears only unvalidated
staging contents after a completed report. `:paper` retains the verified
summary, figure, PDF and their hashes, then removes the preflight and raw
campaign archives. A compacted run remains readable on later `bench` calls.
"""
function cleanup_bench_data(output::AbstractString;mode::Symbol=:keep)
    mode in (:keep,:temporary,:paper) ||
        throw(ArgumentError("cleanup mode must be :keep, :temporary, or :paper"))
    destination=abspath(expanduser(output))
    mode==:keep && return destination
    marker=joinpath(destination,"cleanup.toml")
    report=_verified_bench_report(destination;check_source=!isfile(marker))
    if isfile(marker)
        compact=TOML.parsefile(marker)
        compact["run_signature"]==report["run_signature"] ||
            error("compacted run signature differs from the report")
        if mode==:paper
            for archive in (joinpath(destination,"preflight"),
                joinpath(destination,"benchmark"))
                islink(archive) && error("refusing to clean a linked archive")
                isdir(archive) && rm(archive;recursive=true)
            end
        end
        return destination
    end
    preflight=joinpath(destination,"preflight")
    benchmark=joinpath(destination,"benchmark")
    for archive in (preflight,benchmark)
        islink(archive) && error("refusing to clean a linked archive")
        isfile(joinpath(archive,"campaign.toml")) ||
            error("completed campaign manifest is missing: "*archive)
        TOML.parsefile(joinpath(archive,"campaign.toml"))["status"]=="complete" ||
            error("campaign is incomplete: "*archive)
    end
    configuration=TOML.parsefile(joinpath(benchmark,"configuration.toml"))
    condition=configuration["campaign"]["condition"]
    TOML.parsefile(joinpath(benchmark,"campaign.toml"))["run_signature"]==
        report["run_signature"] || error("campaign and article signatures differ")
    if condition=="isolated"
        qualified=joinpath(dirname(report["figure_pdf"]),
            "qualified_ega3_vector_libraries.pdf")
        isfile(qualified) && _resume_sha(qualified)==report["figure_sha256"] ||
            error("qualified isolated figure is missing or changed")
    end
    if mode==:temporary
        for archive in (preflight,benchmark)
            staging=joinpath(archive,"staging")
            isdir(staging) || continue
            for entry in readdir(staging;join=true)
                rm(entry;recursive=true)
            end
        end
        return destination
    end
    _resume_write(marker,Dict("mode"=>"paper","run_signature"=>report["run_signature"],
        "condition"=>condition,"summary_sha256"=>report["summary_sha256"],
        "figure_sha256"=>report["figure_sha256"],
        "article_sha256"=>report["article_sha256"],
        "completed_utc"=>string(now(UTC))))
    for archive in (preflight,benchmark)
        rm(archive;recursive=true)
    end
    destination
end

"""Run and resume the small EGA3 library comparison under DrWatson's data directory.

Use `bench(; isolated=true)` only when the caller has actually reserved the
machine for measurement. Repeating a call with the same output verifies and
skips completed cases.
`allow_source_changes=true` explicitly accepts code and dependency updates;
old validated cases keep their original revision and new cases record theirs.
"""
function bench(; output::Union{Nothing,AbstractString}=nothing,
    isolated::Bool=false,cleanup::Symbol=:keep,
    show_progress::Bool=true,campaign::Symbol=:external,
    ids=String[],exclude_ids=String[],gpu::Symbol=:auto,article_every_cases::Int=0,
    allow_source_changes::Bool=false)
    campaign in (:external,:techniques) || throw(ArgumentError("campaign must be :external or :techniques"))
    if campaign==:techniques
        isolated || throw(ArgumentError("the technique benchmark requires isolated=true on the dedicated machine"))
        cleanup==:keep || throw(ArgumentError("technique campaigns currently retain their auditable raw archives"))
        destination=isnothing(output) ? DrWatson.datadir(joinpath(dirname(@__DIR__),
            "data","garamonbench","techniques-dedicated-001")) : abspath(expanduser(output))
        return run_technique_campaign(destination;ids,exclude_ids,gpu,show_progress,article_every_cases,allow_source_changes)
    end
    cleanup in (:keep,:temporary,:paper) ||
        throw(ArgumentError("cleanup must be :keep, :temporary, or :paper"))
    destination = isnothing(output) ? DrWatson.datadir("garamonbench", "external-ga-vectors",
        isolated ? "isolated" : "exploratory") : abspath(expanduser(output))
    destination=_prepare_bench_output(destination)
    compact_marker=joinpath(destination,"cleanup.toml")
    if isfile(compact_marker)
        cleanup==:paper && cleanup_bench_data(destination;mode=:paper)
        report=_verified_bench_report(destination;check_source=false)
        marker=TOML.parsefile(compact_marker)
        marker["condition"]==(isolated ? "isolated" : "exploratory") ||
            error("compacted benchmark uses a different isolation condition")
        marker["run_signature"]==report["run_signature"] ||
            error("compacted benchmark signature differs from its report")
        return _compact_bench_result(destination,report)
    end
    root = dirname(@__DIR__)
    preflight = load_config(joinpath(root, "config", "external_ga_vector_preflight.toml"))
    benchmark = load_config(joinpath(root, "config", "external_ga_vector_bench.toml"))
    for config in (preflight, benchmark)
        config["repositories"]["julia"] = pkgdir(Garamon)
    end
    if isolated
        for config in (preflight, benchmark)
            config["campaign"]["condition"] = "isolated"
            config["campaign"]["interference_label"] = ""
        end
    end
    preflight_meter=_campaign_meter("Preflight";enabled=show_progress)
    preflight_output=try
        result=run_resumable_campaign(preflight;
            allow_source_changes,
            output=joinpath(destination,"preflight"),
            on_progress=(archive,completed,total)->
                _campaign_meter_update!(preflight_meter,archive,completed,total))
        _campaign_meter_close!(preflight_meter;complete=true)
        result
    catch
        _campaign_meter_close!(preflight_meter;complete=false)
        rethrow()
    end
    resumable_status(preflight, preflight_output)["status"] == "complete" ||
        error("external GA preflight incomplete")
    condition=isolated ? "isolated" : "exploratory"
    article_source=joinpath(root,"papers","Garamon_research_article_2026-09-27_en.tex")
    benchmark_meter=_campaign_meter("Benchmark";enabled=show_progress)
    function on_progress(archive,completed,total)
        _campaign_meter_update!(benchmark_meter,archive,completed,total)
        isempty(completed) && return
        try
            julia=joinpath(Sys.BINDIR,Base.julia_exename())
            code="using GaramonBench; GaramonBench._refresh_external_article(ARGS[1],ARGS[2])"
            run(`$julia --startup-file=no --threads=1 --project=$root -e $code $archive $condition`)
        catch exception
            @warn "Article update failed; validated benchmark cases remain resumable" exception
        end
    end
    benchmark_output=try
        result=run_resumable_campaign(benchmark;
            output=joinpath(destination,"benchmark"),on_progress,allow_source_changes)
        _campaign_meter_close!(benchmark_meter;complete=true)
        result
    catch
        _campaign_meter_close!(benchmark_meter;complete=false)
        rethrow()
    end
    resumable_status(benchmark, benchmark_output)["status"] == "complete" ||
        error("external GA benchmark incomplete")

    summary_csv,rows=_bench_summary(benchmark,benchmark_output,destination)
    medians=Dict(row.library=>row.median_ns for row in rows)
    figure_dir,paper_dir,signature=_external_article_dirs(benchmark_output,condition)
    figure_pdf=_render_bench_plot(summary_csv,
        joinpath(figure_dir,"ega3_vector_libraries.pdf"))
    _sync_qualified_external_figure(figure_pdf,condition,length(rows),
        length(benchmark["grid"]["strategy"]))
    article_pdf=_compile_bench_article(article_source,figure_dir,paper_dir;
        publish_canonical=isolated)
    _resume_write(joinpath(destination,"report.toml"),
        Dict("summary_csv"=>summary_csv,"summary_sha256"=>_resume_sha(summary_csv),
            "figure_pdf"=>figure_pdf,"figure_sha256"=>_resume_sha(figure_pdf),
            "article_pdf"=>article_pdf,"article_sha256"=>_resume_sha(article_pdf),
            "article_source_sha256"=>_resume_sha(article_source),
            "mixed_source_revisions"=>get(TOML.parsefile(joinpath(benchmark_output,"campaign.toml")),"mixed_source_revisions",false),
            "run_signature"=>signature))
    isolated && _publish_qualified_article_data(destination,
        _verified_bench_report(destination))
    cleanup_bench_data(destination;mode=cleanup)
    println("EGA3 vector product; 1024 pairs per sample; 31 warm samples")
    println(isolated ? "Condition: isolated (declared by caller)" :
        "Condition: exploratory; replay on an isolated machine")
    for strategy in benchmark["grid"]["strategy"]
        println(strategy, ": median ", round(medians[strategy] / 1e3; digits=2),
            " µs per batch")
    end
    println("Archive: ", destination)
    println("CSV: ", summary_csv)
    println("Figure: ", figure_pdf)
    println("Article: ", article_pdf)
    return (;output=destination,
        preflight=cleanup==:paper ? nothing : preflight_output,
        benchmark=cleanup==:paper ? nothing : benchmark_output,
        summary_csv, figure_pdf, article_pdf,
        medians_ns=medians)
end

"""Plan native environments and thread counts without running or saving anything.
The controller may use `-t auto`; measurements use their declared protocol.
"""
function technique_launch_plan(;ids=String[],exclude_ids=String[],gpu::Symbol=:auto)
    gpu in (:auto,:required,:off) || throw(ArgumentError("gpu must be :auto, :required or :off"))
    rows=technique_smoke_plan()
    requested=Set(ids)
    excluded=Set(exclude_ids)
    available=Set(r["id"] for r in rows)
    issubset(requested,available) || error("unknown technique ID")
    issubset(excluded,available) || error("unknown excluded technique ID")
    selected=isempty(requested) ? rows : filter(r->r["id"] in requested,rows)
    filter!(row->row["id"] ∉ excluded,selected)
    isempty(selected) && throw(ArgumentError("no techniques selected after exclusions"))
    groups=Dict{Tuple{String,Int},Vector{String}}()
    sort!(selected;by=row->row["id"] in ("E3","C3","K4") ? 0 : 1)
    for row in selected
        row["environment"]=="gpu" && gpu==:off && continue
        push!(get!(groups,(row["environment"],row["threads"]),String[]),row["id"])
    end
    [(environment=key[1],threads=key[2],ids=groups[key],
        project=normpath(joinpath(dirname(@__DIR__),key[1])))
        for key in sort!(collect(keys(groups));by=k->(k[1]=="gpu",k[2]))]
end

function _check_native_stage_report(report,ids,phase)
    records=TOML.parsefile(report)["technique"]
    expected=phase=="preflight" ? "oracle_passed" : phase=="profiles" ? "captured" : "complete"
    problems=String[]
    for id in ids
        matched=filter(r->r["id"]==id,records)
        if length(matched)!=1
            push!(problems,"Technique "*id*": missing or duplicate progress record")
            continue
        end
        record=only(matched)
        accepted=record["status"]==expected || phase=="benchmark" && record["status"]=="complete_with_budget_skips"
        if !accepted
            push!(problems,"Technique "*id*": "*record["status"]*"; "*
                get(record,"reason","no reason recorded"))
        elseif phase=="benchmark" && !(get(record,"article_status","") in ("updated","wave_refresh") ||
                record["status"]=="complete_with_budget_skips" &&
                get(record,"validated_cases",-1)==0 && get(record,"article_status","")=="budget_skipped_no_measurements")
            @warn "Validated benchmark is complete; article update is pending" id reason=get(record,"article_failure","no successful update recorded")
        end
    end
    isempty(problems) || error("Native stage incomplete:\n"*join(problems,"\n")*
        "\nFull report: "*report)
    nothing
end

function _technique_launch_command(group,output,phase,show_progress,article_every_cases,
                                   allow_source_changes::Bool=false;cpp_cache=nothing,
                                   dimension=nothing,refinement=false)
    code="""
    using DrWatson
    DrWatson.quickactivate($(repr(group.project)))
    samefile(dirname(Base.active_project()),$(repr(group.project))) ||
        error("Native worker activated the wrong project")
    using GaramonBench, TOML
    samefile(pkgdir(GaramonBench),$(repr(dirname(@__DIR__)))) ||
        error("Native worker loaded a different GaramonBench checkout")
    println("Active project: ", Base.active_project())
    phase, output, progress, every, override = ARGS[1:5]
    ids = ARGS[6:end]
    allow_source_changes = override == "true"
    preflight = joinpath(output, "preflight")
    report = phase == "preflight" ? run_technique_smoke(preflight; ids, allow_source_changes) :
        phase == "profiles" ? run_technique_profiles(preflight, joinpath(output, "profiles"); ids) :
        run_technique_bench(preflight, joinpath(output, "benchmark"); ids,
            show_progress=progress=="true", article_every_cases=parse(Int,every), allow_source_changes,
            dimension=$(repr(dimension)), refinement=$(repr(refinement)),
            update_article=$(isnothing(dimension)),
            cpp_reference_cache=get(ENV,"GARAMONBENCH_CPP_REFERENCE_CACHE",nothing))
    records=TOML.parsefile(report)["technique"]
    any(r->r["id"] in ids && r["status"]=="restart_required",records) && exit(75)
    any(r->r["id"] in ids && r["status"]=="resource_unavailable",records) && exit(76)
    GaramonBench._check_native_stage_report(report,ids,phase)
    println("Stage complete: ",phase,"; ",join(ids,", "))
    """
    julia=joinpath(Sys.BINDIR,Base.julia_exename())
    args=[julia,"--startup-file=no","--threads="*string(group.threads)*",0",
        "--gcthreads=1","--project="*group.project,"-e",code,
        string(phase),abspath(output),string(show_progress),string(article_every_cases),string(allow_source_changes)]
    append!(args,group.ids)
    addenv(Cmd(args),"OPENBLAS_NUM_THREADS"=>"1","OMP_NUM_THREADS"=>"1",
        "GARAMONBENCH_CPP_REFERENCE_CACHE"=>cpp_cache)
end

function _kill_detached_worker_processes(token)
    Sys.islinux() || return nothing
    marker="GARAMONBENCH_WORKER_TOKEN="*token
    uid=ccall(:geteuid,Cuint,())
    for name in readdir("/proc")
        pid=tryparse(Int,name)
        (isnothing(pid) || pid==getpid()) && continue
        path=joinpath("/proc",name,"environ")
        try
            stat(path).uid==uid || continue
            # LocalManager detaches workers into separate process groups.
            # Only the exact token inherited from this launch authorizes cleanup.
            marker in split(read(path,String),'\0') || continue
            ccall(:kill,Cint,(Cint,Cint),pid,9)
        catch exception
            exception isa Base.IOError || exception isa SystemError || rethrow()
        end
    end
    nothing
end

function _run_native_stage(command,output,phase,id;terminal=stdout,log_limit=64<<10)
    log_limit>0 || throw(ArgumentError("native log limit must be positive"))
    directory=DrWatson.datadir(joinpath(abspath(output),"logs"))
    mkpath(directory)
    logfile=joinpath(directory,string(phase)*"-"*id*"-"*string(uuid4())*".log")
    pipe=Pipe()
    tail=UInt8[]
    process=nothing
    worker_token=string(uuid4())
    worker_pid=0
    own_group=false
    try
        # Avoid ProcessFailedException: it prints the entire inherited
        # environment and hides the child's scientific or setup failure.
        isolated=Cmd(addenv(command,"GARAMONBENCH_WORKER_TOKEN"=>worker_token);detach=true)
        process=run(pipeline(ignorestatus(isolated);stdout=pipe,stderr=pipe);wait=false)
        worker_pid=getpid(process)
        own_group=Sys.islinux() && worker_pid>0 &&
            ccall(:getpgid,Cint,(Cint,),worker_pid)==worker_pid
        close(pipe.in)
        reaper=@async begin
            wait(process)
            # Descendants can retain the pipe after their parent dies.
            own_group && ccall(:kill,Cint,(Cint,Cint),-worker_pid,9)
            _kill_detached_worker_processes(worker_token)
        end
        while !eof(pipe)
            bytes=readavailable(pipe)
            write(terminal,bytes)
            flush(terminal)
            append!(tail,bytes)
            if length(tail)>log_limit
                deleteat!(tail,1:length(tail)-log_limit)
                # A byte budget must not leave a partial UTF-8 character.
                while !isempty(tail) && (first(tail)&0xc0)==0x80
                    popfirst!(tail)
                end
            end
        end
        wait(process)
        wait(reaper)
    finally
        if !isnothing(process) && process_running(process)
            kill(process,9)
            wait(process)
        end
        # Only this worker's verified private process group: release any
        # resident Julia/C++ descendants after a killed controller as well.
        own_group && ccall(:kill,Cint,(Cint,Cint),-worker_pid,9)
        _kill_detached_worker_processes(worker_token)
        close(pipe)
        write(logfile,tail)
    end
    (;exitcode=process.exitcode,termsignal=process.termsignal,worker_token,worker_pid,
      logfile,tail=String(tail))
end

function _native_stage_failure(result,phase,id;allow_source_changes=false)
    lines=split(result.tail,'\n')
    excerpt=join(last(lines,40),'\n')
    cmake_error=findfirst(line->startswith(line,"CMake Error"),lines)
    if !isnothing(cmake_error) && cmake_error<=length(lines)-40
        cmake_end=min(cmake_error+9,length(lines)-40)
        excerpt=join(lines[cmake_error:cmake_end],'\n')*"\n\n"*excerpt
    end
    "Native "*string(phase)*" stage failed for technique "*id*
        " (exit "*string(result.exitcode)*", signal "*string(result.termsignal)*"). allow_source_changes="*
        string(allow_source_changes)*".\n"*excerpt*"\nChild log: "*result.logfile*
        "\nValidated cases are retained; repeat the same output to resume."
end

function _recover_terminated_case!(output,phase,id,result;directory=joinpath(output,string(phase),id))
    journal=joinpath(directory,"active-case.toml")
    isfile(journal) || return nothing
    _resume_lock(directory) do
        active=TOML.parsefile(journal)
        # A killed startup must never exclude a stale case from an earlier attempt.
        active["worker_token"]==result.worker_token && active["worker_pid"]==result.worker_pid || return nothing
        config=TOML.parsefile(joinpath(directory,"configuration.toml"))
        manifest=TOML.parsefile(joinpath(directory,"campaign.toml"))
        active["run_signature"]==manifest["run_signature"] &&
            active["execution_signature"]==_resume_execution(manifest)["run_signature"] ||
            error("terminated worker journal has an invalid source identity")
        cases=expand_cases(config)
        case=only(filter(c->case_id(c)==active["case_id"],cases))
        case==active["case"] || error("terminated worker journal has different case parameters")
        completed=_resume_progress(directory,cases,manifest["run_signature"],
            get(config["limits"],"samples",11);backend=config["campaign"]["backend"])
        previous_skips=_resume_budget_ids(directory,cases,manifest)
        if !(active["case_id"] in completed || active["case_id"] in previous_skips)
            details=Dict{String,Any}("kind"=>"worker_terminated","signal"=>result.termsignal,
                "exit_code"=>result.exitcode,"worker_pid"=>result.worker_pid,
                "worker_token"=>result.worker_token,"memory_cause_confirmed"=>false,
                "child_log"=>result.logfile)
            _record_resource_skip!(directory,case,manifest,details,
                "Worker terminated by signal $(result.termsignal); memory cause unconfirmed")
        end
        skipped=_resume_budget_ids(directory,cases,manifest)
        _resume_write(joinpath(directory,"progress.toml"),Dict("status"=>"restart_required",
            "completed_ids"=>completed,"budget_skipped_ids"=>skipped,
            "pending_ids"=>setdiff(case_id.(cases),union(completed,skipped))))
        rm(journal;force=true)
        length(completed)+length(skipped)
    end
end

function _run_native_stage_resumable(command,output,phase,id;on_restart=nothing,terminal=stdout,
        directory=joinpath(output,string(phase),id))
    skipped_before=0
    terminal_before=0
    while true
        result=_run_native_stage(command,output,phase,id;terminal)
        result.termsignal in (2,15) && throw(InterruptException())
        if result.termsignal!=0
            advanced=phase==:benchmark ? _recover_terminated_case!(output,phase,id,result;directory) : nothing
            if phase==:benchmark && !isnothing(advanced) && advanced>terminal_before
                terminal_before=advanced
                isnothing(on_restart) || on_restart(result,advanced)
                println(terminal,"Technique ",id,": terminated case recorded; continuing in a fresh worker")
                continue
            end
            return merge(result,(stage_skipped=true,resource_reason=
                "Worker terminated by signal $(result.termsignal); memory cause unconfirmed; remaining route cases unmeasured"))
        elseif result.exitcode==76
            path=phase==:preflight ? joinpath(output,"preflight","quickcheck.toml") :
                phase==:profiles ? joinpath(output,"profiles","profile-progress.toml") :
                joinpath(output,"benchmark","bench-progress.toml")
            record=only(filter(r->r["id"]==id,TOML.parsefile(path)["technique"]))
            record["status"]=="resource_unavailable" || error("invalid resource stage exit")
            return merge(result,(stage_skipped=true,resource_reason=get(record,"reason","memory resource unavailable")))
        elseif phase==:benchmark && result.exitcode==75
            report=TOML.parsefile(joinpath(output,"benchmark","bench-progress.toml"))
            record=only(filter(r->r["id"]==id,report["technique"]))
            skipped_now=length(get(record,"budget_skipped_ids",String[]))
            record["status"]=="restart_required" && skipped_now>skipped_before ||
                error("worker requested restart without a new resource exclusion")
            skipped_before=skipped_now
            isnothing(on_restart) || on_restart(result,skipped_now)
            println(terminal,"Technique ",id,": resource-limited case excluded; continuing in a fresh worker")
            continue
        end
        return merge(result,(stage_skipped=false,resource_reason=""))
    end
end

function _queue_unmeasured_campaign_cases!(output,ids)
    for id in ids
        archive=joinpath(output,"benchmark",id)
        isfile(joinpath(archive,"campaign.toml")) || continue
        config=_technique_archive_config(archive)
        get(config["campaign"],"backend","")=="benchmarktools" || continue
        _resume_lock(archive) do
            cases=expand_cases(config)
            manifest=TOML.parsefile(joinpath(archive,"campaign.toml"))
            _requeue_unmeasured_cases!(archive,cases)
            skipped=_resume_budget_ids(archive,cases,manifest)
            isempty(skipped) && return
            # Retry old resource exclusions once on a new controller launch.
            # Worker restarts in this same launch keep their new exclusions,
            # preventing an endless retry of a case that still exceeds RAM.
            retained=joinpath(archive,"unmeasured-attempts","resource-exclusions",
                string(uuid4()))
            mkpath(retained)
            for caseid in skipped
                mv(joinpath(archive,"budget-skips",caseid*".toml"),
                    joinpath(retained,caseid*".toml"))
            end
            manifest["budget_skipped_ids"]=String[]
            _resume_write(joinpath(archive,"campaign.toml"),manifest)
            @warn "Unmeasured resource-excluded cases returned to the timing queue" id count=length(skipped) retained
        end
    end
    nothing
end

function _refresh_article_before_resume(output;ids=String[],
        refresh=refresh_technique_article,terminal=stdout)
    println(terminal,"Rebuilding article from archived cases before resuming measurements.")
    result=try
        refresh(output;ids)
    catch exception
        exception isa InterruptException && rethrow()
        @warn "Article rebuild failed; continuing the benchmark campaign" output reason=failure_message(exception)
        return nothing
    end
    println(terminal,"Article rebuilt: ",result.article_pdf,
        " (",length(result.figures)," measured figure(s))")
    result
end

"""Run reproducible native groups sequentially, with automatic environment and
thread selection. Ctrl-C retains validated cases; repeat the same output path
to resume. `phase=:preflight` performs no timings; `:profiles` adds bounded
PerfChecker captures; `:benchmark` prepares and runs dedicated-machine grids.
"""
function run_technique_campaign(output;ids=String[],exclude_ids=String[],gpu::Symbol=:auto,
        phase::Symbol=:benchmark,show_progress::Bool=true,
        article_every_cases::Int=0,allow_source_changes::Bool=false,
        refresh_article_on_resume::Bool=true)
    phase in (:preflight,:profiles,:benchmark) || throw(ArgumentError("invalid campaign phase"))
    article_every_cases>=0 || throw(ArgumentError("article_every_cases must be nonnegative"))
    VERSION>=v"1.13" || error("Julia 1.13 or later is required")
    groups=technique_launch_plan(;ids,exclude_ids,gpu)
    destination=_prepare_bench_output(output)
    _resume_lock(destination) do
        julia=joinpath(Sys.BINDIR,Base.julia_exename())
        isempty(exclude_ids) || println("Techniques excluded from this launch: ",
            join(sort!(unique(exclude_ids)),", "))
        # Instantiate every selected environment before measurements, so a
        # later GPU setup cannot change the source fingerprint of a CPU run.
        for project in unique(g.project for g in groups)
            run(`$julia --startup-file=no --threads=1,0 --project=$project -e "using Pkg; Pkg.instantiate()"`)
        end
        if phase==:benchmark
            _queue_unmeasured_campaign_cases!(destination,
                unique(vcat(getproperty.(groups,:ids)...)))
        end
        if phase==:benchmark && refresh_article_on_resume &&
                isdir(joinpath(destination,"benchmark"))
            _refresh_article_before_resume(destination;ids)
        end
        gpu_status=gpu==:off ? "disabled" : "not_requested"
        if any(g->g.environment=="gpu",groups)
            project=normpath(joinpath(dirname(@__DIR__),"gpu"))
            probe_code="using CUDA; exit(CUDA.functional() ? 0 : 2)"
            available=success(run(ignorestatus(`$julia --startup-file=no --threads=1,0 --project=$project -e $probe_code`)))
            gpu_status=available ? "available" : "unavailable"
            !available && gpu==:required && error("GPU required, but CUDA is not functional")
            if !available
                println("GPU unavailable: route 29 is recorded as skipped.")
                filter!(g->g.environment!="gpu",groups)
            end
        end
        records=Dict{String,Any}[]
        blocked=Dict{String,String}()
        multiple_techniques=sum(length(group.ids) for group in groups)>1
        stages=phase==:preflight ? [:preflight] : [:preflight,phase]
        report=joinpath(destination,"launch-progress.toml")
        function save(status)
            _resume_write(report,Dict("status"=>status,"phase"=>string(phase),
                "excluded_ids"=>sort!(unique(exclude_ids)),
                "gpu_status"=>gpu_status,"controller_threads"=>Threads.nthreads(),
                "logical_cpus"=>Sys.CPU_THREADS,"updated_utc"=>string(now(UTC)),
                "groups"=>records))
        end
        save("running")
        cpp_cache=phase==:benchmark ? mktempdir(;prefix="garamon-cpp-reference-") : nothing
        try
            for stage in stages, group in groups, id in group.ids
                if stage!=:preflight && haskey(blocked,id)
                    push!(records,Dict("stage"=>string(stage),"ids"=>[id],
                        "status"=>"skipped_after_preflight","failure"=>blocked[id]))
                    save("running")
                    continue
                end
                # A long grid may retain JIT code and allocator pages. Never
                # carry that process state into the next technique.
                native=merge(group,(ids=[id],))
                println("Stage ",stage,"; threads=",native.threads,
                    "; environment=",native.environment,"; route=",id)
                command=_technique_launch_command(native,destination,stage,
                    show_progress,article_every_cases,allow_source_changes;cpp_cache)
                result=_run_native_stage_resumable(command,destination,stage,id;
                  on_restart=(result,skipped_now)->begin
                    push!(records,Dict("stage"=>string(stage),"environment"=>native.environment,
                        "threads"=>native.threads,"ids"=>native.ids,"status"=>"resource_restart",
                        "resource_progress_count"=>skipped_now,"child_log"=>result.logfile,
                        "signal"=>result.termsignal))
                    save("running")
                  end)
                if result.stage_skipped
                    stage==:preflight && (blocked[id]=result.resource_reason)
                    push!(records,Dict("stage"=>string(stage),"environment"=>native.environment,
                        "threads"=>native.threads,"ids"=>native.ids,"status"=>"resource_unavailable",
                        "exit_code"=>result.exitcode,"signal"=>result.termsignal,
                        "child_log"=>result.logfile,"failure"=>result.resource_reason))
                    println(stderr,"Technique ",id,"; stage ",stage,": resource failure recorded; continuing campaign")
                    save("running")
                    continue
                end
                if result.exitcode!=0
                    failure=_native_stage_failure(result,stage,id;allow_source_changes)
                    push!(records,Dict("stage"=>string(stage),"environment"=>native.environment,
                        "threads"=>native.threads,"ids"=>native.ids,"status"=>"failed",
                        "exit_code"=>result.exitcode,"child_log"=>result.logfile,
                        "failure"=>failure))
                    if id in ("E3","C3") && multiple_techniques && stage in (:preflight,:benchmark)
                        stage==:preflight && (blocked[id]=failure)
                        @warn "Library comparison failed; continuing the other techniques" id stage log=result.logfile
                        save("running")
                        continue
                    end
                    save("failed")
                    error(failure)
                end
                push!(records,Dict("stage"=>string(stage),"environment"=>native.environment,
                    "threads"=>native.threads,"ids"=>native.ids,"status"=>"complete",
                    "child_log"=>result.logfile))
                save("running")
            end
            budget_skipped=any(r->r["status"] in ("resource_restart","resource_unavailable"),records)
            if phase==:benchmark && isfile(joinpath(destination,"benchmark","bench-progress.toml"))
                completed_report=TOML.parsefile(joinpath(destination,"benchmark","bench-progress.toml"))
                budget_skipped|=any(r->r["status"]=="complete_with_budget_skips",completed_report["technique"])
            end
            stage_failed=any(r->r["status"]=="failed",records)
            save(stage_failed ? "complete_with_stage_failures" :
                budget_skipped ? "complete_with_budget_skips" :
                gpu_status=="unavailable" ? "complete_gpu_skipped" : "complete")
        catch exception
            save(exception isa InterruptException ? "interrupted" : "failed")
            rethrow()
        finally
            isnothing(cpp_cache) || rm(cpp_cache;recursive=true)
        end
        report
    end
end
