import Libdl

const _CPP_REFERENCE_ADAPTER = "garamon_cpp_reference"
const _CPP_REFERENCE_OPERATIONS = Dict(:geometric=>0,:wedge=>1,:left=>2,:right=>3,:sum_products=>4)
const _CPP_REFERENCE_SOURCE = joinpath(dirname(@__DIR__),"adapters","cpp_matched","reference.cpp")
const _CPP_REFERENCE_CACHE_AXES = ("capacity_plans","eviction_exponent","frequency_slots","draw_seed")

# Only identical fixture contracts are paired. These translators consume the
# original generator's operands and independent expected coefficients.
const _CPP_REFERENCE_FIXTURES = Dict(
    "garamon_julia"=>:vectors,
    "garamon_generated_product"=>:vectors,
    "garamon_cpu_threaded_packed"=>:vectors,
    "garamon_dense_global"=>:dense,
    "garamon_grade_product"=>:supported,
    "garamon_target_coefficient"=>:supported,
    "garamon_product_followup"=>:selected_product,
    "garamon_triple_join"=>:supported,
    "garamon_exact_triple_selector"=>:supported,
    "garamon_binary_rank"=>:fixed,
    "garamon_binary_rank_compact_workspace"=>:fixed,
    "garamon_coordinate_subspace"=>:subspace,
    "garamon_plan_cache"=>:trace,
    "garamon_expression_dag"=>:dag,
    "garamon_materialized_trie"=>:trie,
    "garamon_pfaffian_scalar"=>:scalar_chain,
    "garamon_cpu_processes"=>:process_batch,
    "garamon_adaptive_radix"=>:sparse_wedge,
    "garamon_split_matrix"=>:aggregate,
    "garamon_exact_tensor_train"=>:tensor,
    "garamon_wavefront"=>:wavefront,
    "gpu_packed_exact"=>:gpu_batch,
)

function _cpp_reference_fixture(kind,f,case)
    n=case["dimension"]
    diagonal = hasproperty(f,:diagonal) ? f.diagonal : ones(Int,n)
    operation = hasproperty(f,:operation) ? f.operation : :geometric
    expected = get(f,:expected,nothing)
    layout=:matrix
    scalar=Float64
    varying_outputs=false
    if kind in (:vectors,:dense,:supported,:fixed,:trace)
        targets = kind==:vectors ? f.output_masks :
            kind==:dense ? (0:(1<<f.n)-1) : f.targets
        supports = kind in (:vectors,:dense) ? (f.masks,f.masks) :
            kind==:fixed ? (f.left,f.right) : f.supports
        requests = [map(zip,kind==:trace ? supports[f.selected[t]] : supports,values)
            for (t,values) in enumerate(f.coefficients)]
    elseif kind==:selected_product
        requests=f.requests
        targets=f.targets
    elseif kind==:subspace
        targets=f.targets
        requests=[map(zip,(f.left,f.right),f.values)]
        expected=reshape(expected,:,1)
        layout=:vector
    elseif kind==:dag
        a,b,c=f.coefficients
        targets=0:(1<<f.n)-1
        requests=[(a,b,f.structure=="shared" ? b : c),
                  (f.changed,b,f.structure=="shared" ? b : c)]
        operation=:sum_products
    elseif kind==:trie
        targets=f.targets
        requests=fill((f.left,f.right),f.horizon)
        expected=repeat(expected,1,f.horizon)
        operation=:wedge
        layout=f.horizon==1 ? :vector : :vectors
    elseif kind==:scalar_chain
        diagonal=[f.G[i,i] for i in 1:n]
        chain=[[(1<<(i-1),f.V[i,j]) for i in 1:n if !iszero(f.V[i,j])] for j in 1:f.k]
        targets=[0]
        requests=fill(chain,f.horizon)
        expected=fill(f.expected,1,f.horizon)
        layout=:vector
    elseif kind==:process_batch
        targets=f.fixture.plan.output_masks
        requests=[map(Garamon._terms,f.fixture.inputs[mod1(t,4)]) for t in 1:f.batch]
    elseif kind==:sparse_wedge
        requests=f.inputs
        targets=sort!(unique([a|b for (left,right) in requests
            for a in keys(left) for b in keys(right) if iszero(a&b)]))
        operation=:wedge
        layout=:dictionaries
    elseif kind==:aggregate
        diagonal=[iseven(i) ? -1 : 1 for i in 1:n]
        targets=0:(1<<n)-1
        requests=collect(zip(f.left_pool[f.indices],f.right_terms))
        expected=reshape(expected,:,1)
        layout=:aggregate
    elseif kind==:tensor
        targets=0:(1<<n)-1
        coefficient(mask,z,o)=prod(iszero(mask & (1<<(i-1))) ? z[i] : o[i] for i in 1:n)
        left=[(mask,coefficient(mask,f.left_zero,f.left_one)) for mask in targets]
        right=[(mask,coefficient(mask,f.right_zero,f.right_one)) for mask in targets]
        requests=fill((left,right),f.horizon)
        expected=repeat(expected,1,f.horizon)
        scalar=Int64
        layout=f.horizon==1 ? :vector : :vectors
    elseif kind==:wavefront
        targets=f.targets
        requests=f.episodes
        scalar=Int64
        layout=:vector
        varying_outputs=true
    else
        batch=Main.gpu_make_batch(f,case["horizon"])
        targets=batch.plan.output_masks
        diagonal=batch.plan.diagonal
        requests=[map(Garamon._terms,f.inputs[mod1(t,4)]) for t in 1:case["horizon"]]
        oracle=[Main.rank_oracle(f,pair...,(:all,0)) for pair in f.inputs]
        expected=[get(oracle[mod1(t,4)],mask,0) for mask in targets, t in 1:case["horizon"]]
    end
    (;diagonal,targets,requests,expected,operation,layout,scalar,varying_outputs)
end

function _cpp_reference_original(case)
    original=copy(case)
    original["adapter"]=pop!(original,"reference_adapter")
    original["baseline_required"]=true
    original
end

function _cpp_reference_match_id(case)
    if case["adapter"]=="garamon_plan_cache"
        return case_id(Dict(key=>value for (key,value) in case if key ∉ _CPP_REFERENCE_CACHE_AXES))
    end
    case["adapter"]=="garamon_product_followup" &&
        return case_id(Dict(key=>value for (key,value) in case if key!="scenario"))
    case_id(case)
end

function _cpp_reference_config(config)
    defaults=config["case_defaults"]
    adapter=defaults["adapter"]
    haskey(_CPP_REFERENCE_FIXTURES,adapter) || return nothing
    all(operation->haskey(_CPP_REFERENCE_OPERATIONS,Symbol(operation)),
        get(config["grid"],"operation",["geometric"])) ||
        return nothing
    result=deepcopy(config)
    result["case_defaults"]["reference_adapter"]=adapter
    result["case_defaults"]["adapter"]=_CPP_REFERENCE_ADAPTER
    result["case_defaults"]["baseline_required"]=false
    get!(result,"repositories",Dict{String,Any}())["cpp"]="artifact:garamon_cpp"
    if adapter=="garamon_plan_cache"
        for axis in _CPP_REFERENCE_CACHE_AXES
            haskey(result["grid"],axis) && (result["grid"][axis]=result["grid"][axis][1:1])
        end
    end
    adapter=="garamon_product_followup" && (result["grid"]["scenario"]=["direct"])
    result
end

# The C ABI uses signed Cint masks. Large configurations use a bounded
# generation attempt instead of assuming that the build will be feasible.
const _CPP_REFERENCE_MAX_DIMENSION = 30

function _cpp_reference_command(command,log;large=false)
    # Use the same toolchain as the other native comparisons.
    timeout=Sys.which("timeout")
    if large
        prlimit=Sys.which("prlimit")
        (isnothing(timeout) || isnothing(prlimit)) &&
            error("bounded large Garamon C++ builds require timeout and prlimit")
        bounded=Cmd(`$timeout -k 5s 30s $prlimit --as=2147483648 -- $(command.exec)`;dir=command.dir)
    else
        bounded=isnothing(timeout) ? command :
            Cmd(`$timeout -k 5s 300s $(command.exec)`;dir=command.dir)
    end
    open(log,"a") do io
        if !success(pipeline(addenv(bounded,cpp_toolchain_environment()...);stdout=io,stderr=io))
            lines=readlines(log)
            error("Garamon C++ build failed: "*join(last(lines,min(12,length(lines))),"\n"))
        end
    end
end

function _cpp_reference_library(cache,diagonal,scalar=Float64)
    key=string(scalar)*":"*join(diagonal,",")
    directory=joinpath(cache,"metric-"*first(bytes2hex(sha256(key)),16))
    library=joinpath(directory,"reference.so")
    isfile(library) && return library
    failure=joinpath(directory,"unavailable.txt")
    isfile(failure) && error(read(failure,String))
    mkpath(directory)
    try
        _cpp_reference_compile(cache,directory,diagonal,scalar,library)
    catch exception
        exception isa InterruptException && rethrow()
        write(failure,failure_message(exception))
        rethrow()
    end
    library
end

function _cpp_reference_compile(cache,directory,diagonal,scalar,library)
    root=ensure_cpp_source()
    (;cmake,cc,cxx,ninja,eigen,eigen_include)=cpp_toolchain()
    log=joinpath(directory,"build.log")
    generator=joinpath(cache,"generator")
    binary=joinpath(generator,"garamon_generator")
    if !isfile(binary)
        _cpp_reference_command(`$cmake -G Ninja -S $root -B $generator -DCMAKE_MAKE_PROGRAM=$ninja -DCMAKE_C_COMPILER=$cc -DCMAKE_CXX_COMPILER=$cxx -DEigen3_DIR=$eigen -DEIGEN3_INCLUDE_DIR=$eigen_include -DCMAKE_BUILD_TYPE=Release`,log)
        _cpp_reference_command(`$cmake --build $generator --target garamon_generator --parallel 1`,log)
    end
    n=length(diagonal)
    config=read(joinpath(root,"conf","e3ga.conf"),String)
    metric=join((join((i==j ? diagonal[i] : 0 for j in 1:n),' ') for i in 1:n),'\n')
    namespace="gbref_"*last(basename(directory),16)
    # The pinned generator can emit a reference to a precomputed function
    # whose entire grade block vanishes in a degenerate metric.
    precomputed=any(iszero,diagonal) ? "0" : n<=8 ? "256" : "32"
    for (tag,value) in (("namespace",namespace),("dimension",string(n)),
                        ("metric",metric),("basis vector name",join(("_"*string(i) for i in 1:n),' ')),
                        ("max dimension precomputed products",precomputed),
                        ("max dimension basis accessor",n<=8 ? "256" : "32"))
        config=replace(config,Regex("<"*tag*">[^<]*</"*tag*">") =>
            "<"*tag*">\n"*value*"\n</"*tag*">")
    end
    file=joinpath(directory,"metric.conf")
    write(file,config)
    generation=joinpath(directory,"generated")
    mkpath(joinpath(generation,"output"))
    islink(joinpath(directory,"data")) || symlink(joinpath(root,"data"),joinpath(directory,"data"))
    _cpp_reference_command(Cmd(`$binary $file`;dir=generation),log;large=n>20)
    headers=joinpath(generation,"output","garamon_"*namespace,"src")
    header="-DGB_REFERENCE_HEADER=\""*namespace*"/Mvec.hpp\""
    scope="-DGB_REFERENCE_NAMESPACE="*namespace
    flags=scalar===Int64 ? ["-DGB_REFERENCE_INT64"] : String[]
    built=joinpath(directory,"building.so")
    _cpp_reference_command(`$cxx -std=c++17 -O3 -fno-fast-math -ffp-contract=off -fPIC -shared $header $scope $flags -I$headers -I$eigen_include $_CPP_REFERENCE_SOURCE -o $built`,log;large=n>20)
    mv(built,library)
    library
end

function _cpp_reference_oracle(f,result)
    if f.layout in (:vector,:aggregate)
        return result==vec(f.expected)
    elseif f.layout==:vectors
        return result==collect(eachcol(f.expected))
    end
    result==f.expected
end

function _cpp_reference_prepare(fixture,library_path,::Type{F}) where {F}
    offsets=Cint[0]
    masks=Cint[]
    values=F[]
    for operands in fixture.requests, terms in operands
        for (mask,value) in terms
            push!(masks,mask)
            push!(values,value)
        end
        push!(offsets,length(masks))
    end
    targets=Cint.(collect(fixture.targets))
    width=fixture.varying_outputs ? 1 : length(targets)
    arity=length(first(fixture.requests))
    library=Libdl.dlopen(library_path)
    try
        prepare=Libdl.dlsym(library,:gb_reference_prepare)
        execute=Libdl.dlsym(library,:gb_reference_execute)
        destroy=Libdl.dlsym(library,:gb_reference_destroy)
        batch=ccall(prepare,Ptr{Cvoid},(Ptr{Cint},Ptr{Cint},Ptr{F},Cint,Cint,Ptr{Cint},Cint,Cint,Cint,Cint),
            offsets,masks,values,length(fixture.requests),arity,targets,width,
            _CPP_REFERENCE_OPERATIONS[fixture.operation],fixture.layout==:aggregate,fixture.varying_outputs)
        batch==C_NULL && error("Garamon C++ could not prepare the benchmark operands")
        (;fixture,library,batch,execute,destroy,width)
    catch
        Libdl.dlclose(library)
        rethrow()
    end
end

_cpp_reference_execute(state)=_cpp_reference_execute(state,state.fixture.scalar)

function _cpp_reference_execute(state,::Type{F}) where {F}
    f=state.fixture
    columns=f.layout==:aggregate ? 1 : length(f.requests)
    output=Matrix{F}(undef,state.width,columns)
    ccall(state.execute,Cint,(Ptr{Cvoid},Ptr{F}),state.batch,output)==0 ||
        error("Garamon C++ could not execute the benchmark episode")
    f.layout in (:aggregate,:vector) && return vec(output)
    f.layout==:vectors && return [output[:,t] for t in axes(output,2)]
    if f.layout==:dictionaries
        return [Dict(mask=>output[i,t] for (i,mask) in enumerate(f.targets)
                     if !iszero(output[i,t])) for t in axes(output,2)]
    end
    output
end

function _cpp_reference_register(source,cache)
    kind=_CPP_REFERENCE_FIXTURES[source.name]
    register_adapter!(BenchmarkAdapter(name=_CPP_REFERENCE_ADAPTER,
        generate=(case,dir,rng)->begin
            original=_cpp_reference_original(case)
            fixture=source.generate(original,dir,rng)
            _cpp_reference_fixture(kind,fixture,case)
        end,
        build=(f,case,dir)->(;fixture=f,library=_cpp_reference_library(cache,f.diagonal,f.scalar)),
        prepare=(built,case,dir)->_cpp_reference_prepare(built.fixture,built.library,built.fixture.scalar),
        execute=_cpp_reference_execute,
        oracle=(state,result)->_cpp_reference_oracle(state.fixture,result),
        cleanup=state->begin
            ccall(state.destroy,Cvoid,(Ptr{Cvoid},),state.batch)
            Libdl.dlclose(state.library)
        end,
        diagnostics=(state,case,dir)->Dict("source_revision"=>CPP_SOURCE_REVISION,
            "original_case_id"=>case_id(_cpp_reference_original(case))),
        contract="Garamon C++ generated algebra; same operands, coefficients and independent oracle");
        replace=true)
end

_cpp_reference_root(archive,id) = joinpath(dirname(dirname(archive)),"cpp-reference",id)

struct CppReferenceLimit <: Exception
    status::String
    reason::String
end
Base.showerror(io::IO,exception::CppReferenceLimit)=print(io,exception.reason)

function _cpp_reference_limit_path(output)
    joinpath(dirname(output),"budget-limits",basename(output)*".toml")
end

_cpp_reference_implementation_hash() =
    bytes2hex(sha256(vcat(read(@__FILE__),read(_CPP_REFERENCE_SOURCE))))

function _cpp_reference_limit(output,config)
    path=_cpp_reference_limit_path(output)
    isfile(path) || return nothing
    record=TOML.parsefile(path)
    record["configuration_sha256"]==bytes2hex(sha256(canonical_toml(_resume_config(config)))) &&
        get(record,"implementation_sha256","")==_cpp_reference_implementation_hash() &&
        record["machine_sha256"]==_resume_machine()["sha256"] ? record : nothing
end

function _save_cpp_reference_limit(output,config,exception)
    path=_cpp_reference_limit_path(output)
    mkpath(dirname(path))
    _resume_write(path,Dict("status"=>exception.status,"reason"=>exception.reason,
        "configuration_sha256"=>bytes2hex(sha256(canonical_toml(_resume_config(config)))),
        "implementation_sha256"=>_cpp_reference_implementation_hash(),
        "machine_sha256"=>_resume_machine()["sha256"]))
end

function _cpp_reference_slow(row,julia_archive,output,id)
    cpp_dir=joinpath(output,"cases",id)
    reference_case=TOML.parsefile(joinpath(cpp_dir,"case.toml"))
    julia_case=_cpp_reference_original(reference_case)
    julia_dir=joinpath(julia_archive,"cases",case_id(julia_case))
    all(isfile(joinpath(julia_dir,file)) for file in ("completion.toml","samples.csv","verdict.toml")) ||
        return nothing
    cpp_ns=median(_bench_warm_times(joinpath(cpp_dir,"samples.csv")))
    cpp_ns>=100_000_000 || return nothing
    julia_manifest=TOML.parsefile(joinpath(julia_archive,"campaign.toml"))
    julia_config=_technique_archive_config(julia_archive)
    julia_marker=_resume_verify_case(julia_dir,julia_case,julia_manifest["run_signature"],
        julia_config["limits"]["samples"];backend="benchmarktools")
    cpp_manifest=TOML.parsefile(joinpath(output,"campaign.toml"))
    cpp_marker=TOML.parsefile(joinpath(cpp_dir,"completion.toml"))
    _cpp_fixture_sources(Dict(),row,output,cpp_manifest,cpp_marker)==
        _cpp_fixture_sources(Dict(),row,julia_archive,julia_manifest,julia_marker) || return nothing
    samples=_bench_phase_times(joinpath(julia_dir,"samples.csv"),"baseline_warm")
    if isempty(samples)
        verdict=TOML.parsefile(joinpath(julia_dir,"verdict.toml"))
        samples=TOML.parsefile(normpath(joinpath(julia_dir,verdict["baseline_cache_file"])))["time_ns"]
    end
    julia_ns=median(samples)
    julia_ns>0 && cpp_ns>=100*julia_ns ?
        CppReferenceLimit("too_slow","Validated batch "*id*" took "*
            string(round(cpp_ns/julia_ns;sigdigits=3))*" times the same-input direct Garamon.jl baseline") :
        nothing
end

function _cpp_reference_shards(config)
    reference=_cpp_reference_config(config)
    isnothing(reference) && return NamedTuple[]
    grid=reference["grid"]
    shards=NamedTuple[]
    for n in sort(get(grid,"dimension",Int[])), signature in get(grid,"signature",[""])
        2<=n<=_CPP_REFERENCE_MAX_DIMENSION || continue
        shard=deepcopy(reference)
        shard["grid"]["dimension"]=[n]
        haskey(grid,"signature") && (shard["grid"]["signature"]=[signature])
        count=length(expand_cases(shard))
        count==0 && continue
        name="n"*string(n)*(isempty(signature) ? "" : "-"*signature)
        push!(shards,(;name,config=shard,count))
    end
    shards
end

function _run_bounded_cpp_shard(row,shard,output,cache,julia_archive;allow_source_changes)
    # Large native products may stay inside one foreign call past the normal
    # Julia case guard. Keep that call in a process the worker can stop.
    code="""
    using GaramonBench, TOML
    config, adapter, output, cache, override, julia_archive, technique = ARGS
    config=TOML.parse(config)
    GaramonBench.include_technique_adapter(adapter,config)
    source=GaramonBench.ADAPTERS[config["case_defaults"]["reference_adapter"]]
    Base.invokelatest(GaramonBench._cpp_reference_register,source,cache)
    row=only(filter(r->r["id"]==technique,technique_smoke_plan()))
    seen=Set{String}()
    try
        Base.invokelatest(run_resumable_campaign,config;output,allow_source_changes=override=="true",
            on_progress=(archive,completed,total)->begin
                for id in setdiff(completed,seen)
                    push!(seen,id)
                    length(completed)==total && break
                    limit=GaramonBench._cpp_reference_slow(row,julia_archive,archive,id)
                    isnothing(limit) || throw(limit)
                end
            end)
    catch exception
        exception isa GaramonBench.CppReferenceLimit || rethrow()
        GaramonBench._save_cpp_reference_limit(output,config,exception)
        exit(77)
    end
    """
    julia=joinpath(Sys.BINDIR,Base.julia_exename())
    project=dirname(Base.active_project())
    threads=string(Threads.nthreads())*",0"
    adapter=joinpath(dirname(@__DIR__),row["adapter"])
    config=canonical_toml(shard.config)
    token=get(ENV,"GARAMONBENCH_WORKER_TOKEN",string(uuid4()))
    command=`$julia --startup-file=no --threads=$threads --gcthreads=1 --project=$project -e $code $config $adapter $output $cache $(string(allow_source_changes)) $julia_archive $(row["id"])`
    child=run(ignorestatus(Cmd(addenv(command,"GARAMONBENCH_WORKER_TOKEN"=>token);detach=true));wait=false)
    pid=getpid(child)
    own_group=Sys.islinux() && pid>0 && ccall(:getpgid,Cint,(Cint,),pid)==pid
    journal=joinpath(output,"active-case.toml")
    heartbeat=stat(journal).mtime
    seconds=get(shard.config["limits"],"case_seconds",120)
    deadline=time()+max(120,seconds)
    try
        while process_running(child)
            sleep(0.25)
            stamp=stat(journal).mtime
            if stamp!=heartbeat
                heartbeat=stamp
                deadline=time()+seconds
            end
            time()<deadline || throw(CppReferenceLimit("deadline_exceeded",
                "Garamon C++ exceeded the case time budget"))
        end
        child.exitcode==77 && return nothing
        success(child) || error("Garamon C++ worker failed with exit "*string(child.exitcode))
    finally
        if process_running(child)
            own_group ? ccall(:kill,Cint,(Cint,Cint),-pid,9) : kill(child,Base.SIGKILL)
        end
        wait(child)
        _kill_detached_worker_processes(token)
    end
end

function _run_cpp_reference(row,config,archive,cache;allow_source_changes=false,dimension=nothing)
    shards=_cpp_reference_shards(config)
    isnothing(dimension) || filter!(s->only(s.config["grid"]["dimension"])==dimension,shards)
    dimensions=isnothing(dimension) ? get(config["grid"],"dimension",Int[]) : [dimension]
    unsupported=_cpp_reference_config(config)===nothing ? Int[] :
        filter(n->n>_CPP_REFERENCE_MAX_DIMENSION,dimensions)
    isempty(shards) && return Dict("status"=>isempty(unsupported) ? "no_matching_contract" :
        "unsupported_dimension","unsupported_dimensions"=>unsupported,"validated_cases"=>0)
    source=ADAPTERS[config["case_defaults"]["adapter"]]
    _cpp_reference_register(source,cache)
    results=Dict{String,Any}[]
    for shard in shards
        output=joinpath(_cpp_reference_root(archive,row["id"]),shard.name)
        record=Dict{String,Any}("group"=>shard.name,"planned_cases"=>shard.count)
        try
            if !isnothing(_cpp_reference_limit(output,shard.config))
                merge!(record,_cpp_reference_limit(output,shard.config))
            elseif only(shard.config["grid"]["dimension"])>=12 &&
                    !_completed_technique_archive(shard.config,output)
                _run_bounded_cpp_shard(row,shard,output,cache,archive;allow_source_changes)
                limit=_cpp_reference_limit(output,shard.config)
                isnothing(limit) ? (record["status"]="complete") : merge!(record,limit)
            else
                Base.invokelatest(run_resumable_campaign,shard.config;output,allow_source_changes)
                record["status"]="complete"
            end
        catch exception
            exception isa InterruptException && rethrow()
            exception isa CppReferenceLimit && _save_cpp_reference_limit(output,shard.config,exception)
            record["status"]=exception isa CppReferenceLimit ? exception.status : "incomplete"
            record["reason"]=failure_message(exception)
            @warn "Garamon C++ reference group incomplete" technique=row["id"] group=shard.name reason=record["reason"]
        end
        status=isfile(joinpath(output,"campaign.toml")) ?
            resumable_status(shard.config,output) : Dict("completed_ids"=>String[])
        record["validated_cases"]=length(status["completed_ids"])
        push!(results,record)
        println("Technique ",row["id"]," Garamon C++ ",shard.name,": ",
            record["validated_cases"],"/",shard.count," validated reference cases")
    end
    Dict("status"=>all(r->r["status"]=="complete",results) && isempty(unsupported) ? "complete" : "partial",
        "validated_cases"=>sum(r["validated_cases"] for r in results),"groups"=>results,
        "unsupported_dimensions"=>unsupported)
end
