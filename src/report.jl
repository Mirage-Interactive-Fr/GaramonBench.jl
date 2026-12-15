# Resolve article artifacts against the package's DrWatson layout, even when
# the CUDA environment is active. Keep CPU and GPU figures in one manuscript.
_article_plotsdir(parts...) = DrWatson.plotsdir(
    joinpath(dirname(@__DIR__),"plots",parts...))
_article_papersdir(parts...) = DrWatson.papersdir(
    joinpath(dirname(@__DIR__),"papers",parts...))
_article_processed_techniques() = DrWatson.datadir(
    joinpath(dirname(@__DIR__),"data","processed","garamonbench","techniques"))

function _bench_phase_times(sample_file,selected_phase)
    lines=readlines(sample_file)
    isempty(lines) && error("empty sample file: "*sample_file)
    header=split(first(lines),',')
    phase=findfirst(==("phase"),header)
    time=findfirst(==("time_ns"),header)
    (isnothing(phase) || isnothing(time)) && error("sample schema changed")
    values=Float64[]
    for line in lines[2:end]
        fields=split(line,',')
        length(fields)==length(header) || error("sample width changed")
        fields[phase]==selected_phase && push!(values,parse(Float64,fields[time]))
    end
    values
end

_bench_warm_times(sample_file)=_bench_phase_times(sample_file,"warm")

function _technique_archived_cases(config,manifest;archive="")
    cases=expand_cases(config)
    expected=get(manifest,"case_ids",nothing)
    isnothing(expected) && return cases
    by_id=Dict(case_id(case)=>case for case in cases)
    actual=Set(keys(by_id))
    recorded=Set(expected)
    length(expected)==length(cases) && length(recorded)==length(expected) &&
        actual==recorded ||
        error("Archived benchmark case set differs from its configuration: "*archive*
            " (missing "*string(length(setdiff(recorded,actual)))*
            ", unexpected "*string(length(setdiff(actual,recorded)))*")")
    # TOML round-tripping can change dictionary traversal and Cartesian-grid
    # enumeration. Keep the archive's original order after matching identities.
    [by_id[id] for id in expected]
end

"""Read only oracle-validated case outputs; preserve each parameter tuple.
Ratios always use the standard baseline on that exact case, including cached
baseline measurements. They never compare different scenario inputs.
"""
function _cpp_reference_timings(row,archive,original_manifest)
    timings=Dict{String,NamedTuple}()
    root=_cpp_reference_root(archive,row["id"])
    isdir(root) || return timings
    for group in readdir(root;join=true)
        isfile(joinpath(group,"campaign.toml")) || continue
        try
            manifest=TOML.parsefile(joinpath(group,"campaign.toml"))
            manifest["condition"]=="isolated" &&
                manifest["machine"]["sha256"]==original_manifest["machine"]["sha256"] || continue
            config=_technique_archive_config(group)
            samples=config["limits"]["samples"]
            fixture_sources=Dict{String,Vector{String}}()
            for case in expand_cases(config)
                case["adapter"]==_CPP_REFERENCE_ADAPTER || error("unexpected C++ reference adapter")
                directory=joinpath(group,"cases",case_id(case))
                isfile(joinpath(directory,"completion.toml")) || continue
                marker=_resume_verify_case(directory,case,manifest["run_signature"],samples;
                    backend="benchmarktools")
                warm=_bench_warm_times(joinpath(directory,"samples.csv"))
                length(warm)==samples && all(t->isfinite(t) && t>0,warm) ||
                    error("invalid C++ reference timings")
                id=_cpp_reference_match_id(_cpp_reference_original(case))
                timings[id]=(median_ns=median(warm),
                    sources=_cpp_fixture_sources(fixture_sources,row,group,manifest,marker))
            end
        catch exception
            exception isa InterruptException && rethrow()
            @warn "C++ reference data could not be read" group reason=failure_message(exception)
        end
    end
    timings
end

function _cpp_fixture_sources(cache,row,archive,manifest,marker)
    signature=get(marker,"execution_signature",manifest["run_signature"])
    get!(cache,signature) do
        initial=signature==manifest["run_signature"]
        execution=initial ? manifest :
            only(r for r in manifest["source_revisions"] if r["run_signature"]==signature)
        repositories=execution["repositories"]
        files=Dict(f["path"]=>f["sha256"] for f in repositories["benchmark"]["files"])
        sources=[get(files,row["adapter"],"")]
        if row["id"] in ("02","08","09","14","27")
            # The archived generator can be identical even if the same file's
            # Julia preparation or execution kernels were later refactored.
            revision_root=initial ? archive : joinpath(archive,"revisions",signature)
            relative="adapters/julia_products_kernels.jl"
            snapshot=joinpath(revision_root,"sources","benchmark",relative)
            digest=get(files,relative,"")
            generator=if isfile(snapshot) && _resume_sha(snapshot)==digest
                match(r"(?ms)^function gb_generate_vectors\(.*?^end\s*$",read(snapshot,String))
            else
                nothing
            end
            push!(sources,isnothing(generator) ? digest : bytes2hex(sha256(strip(generator.match))))
        elseif row["id"]=="26"
            push!(sources,get(files,"adapters/garamon_triple_join.jl",""))
        elseif row["id"] in ("28","29")
            push!(sources,repositories["julia"]["sha256"])
        end
        sources
    end
end

function _technique_report_rows(row,config,archive)
    manifest=TOML.parsefile(joinpath(archive,"campaign.toml"))
    manifest["condition"]=="isolated" ||
        error("article technique plots require an isolated campaign")
    config["campaign"]["condition"]=="isolated" || error("unqualified report configuration")
    samples=config["limits"]["samples"]
    cpp_timings=_cpp_reference_timings(row,archive,manifest)
    fixture_sources=Dict{String,Vector{String}}()
    rows=NamedTuple[]
    parameters=Dict{String,Any}()
    for case in _technique_archived_cases(config,manifest;archive)
        id=case_id(case)
        directory=joinpath(archive,"cases",id)
        isfile(joinpath(directory,"completion.toml")) || continue
        marker=_resume_verify_case(directory,case,manifest["run_signature"],samples;
            backend="benchmarktools")
        get(case,"baseline_required",false)===true || error("article case has no standard baseline")
        verdict=TOML.parsefile(joinpath(directory,"verdict.toml"))
        sample_file=joinpath(directory,"samples.csv")
        warm=_bench_warm_times(sample_file)
        baseline=_bench_phase_times(sample_file,"baseline_warm")
        if isempty(baseline)
            baseline=TOML.parsefile(normpath(joinpath(directory,
                verdict["baseline_cache_file"])))["time_ns"]
        end
        length(warm)==length(baseline)==samples || error("incomplete paired timing samples")
        all(isfinite,warm) && all(isfinite,baseline) &&
            all(>=(0),warm) && all(>=(0),baseline) || error("invalid timing samples")
        value=median(warm)
        reference=median(baseline)
        ratio=reference>0 ? value/reference : NaN
        cpp=isempty(cpp_timings) ? nothing : get(cpp_timings,_cpp_reference_match_id(case),nothing)
        cpp_time=!isnothing(cpp) && cpp.sources==_cpp_fixture_sources(fixture_sources,row,archive,manifest,marker) ?
            cpp.median_ns : nothing
        push!(rows,(technique=row["id"],case_id=id,
            execution_signature=get(marker,"execution_signature",manifest["run_signature"]),
            dimension=get(case,"dimension",0),
            family=string(get(case,"family",get(case,"signature","scenario"))),
            strategy=string(get(case,"strategy","")),
            support=string(get(case,"support","")),
            grade_pair=string(get(case,"grade_pair","")),
            operation=string(get(case,"operation","")),
            trace=string(get(case,"trace","")),
            scenario=string(get(case,"scenario","")),
            structure=string(get(case,"structure","")),
            signature=string(get(case,"signature","")),
            horizon=string(get(case,"horizon","")),
            request_index=string(get(case,"request_index","")),
            capacity_plans=string(get(case,"capacity_plans","")),
            eviction_exponent=string(get(case,"eviction_exponent","")),
            frequency_slots=string(get(case,"frequency_slots","")),
            draw_seed=string(get(case,"draw_seed","")),
            seed=case["seed"],samples=samples,median_ns=value,
            q25_ns=quantile(warm,0.25),q75_ns=quantile(warm,0.75),
            baseline_name=verdict["baseline_name"],baseline_median_ns=reference,
            cpp_baseline_median_ns=cpp_time,
            cpp_time_ratio=isnothing(cpp_time) ? nothing : value/cpp_time,
            time_ratio=ratio,over_baseline_budget=isfinite(ratio) && ratio>10,
            condition="isolated"))
        parameters[id]=case
    end
    rows,parameters
end

_technique_cpp_ratio(row)=get(row,:cpp_time_ratio,nothing)

const _TECHNIQUE_PLOT_AXES=("strategy","support","grade_pair","trace",
    "scenario","corpus","chain_length","structure","horizon","request_index","operation","signature","family","capacity_plans",
    "eviction_exponent","frequency_slots","draw_seed")

const _TECHNIQUE_AXIS_MEANING=Dict(
    "strategy"=>"algorithmic route",
    "support"=>"pattern of nonzero input blades",
    "grade_pair"=>"grades of the two operands",
    "trace"=>"order of cache-context requests",
    "scenario"=>"workload sequence",
    "corpus"=>"pattern of active vector coordinates",
    "chain_length"=>"number of vectors in the ordered product",
    "structure"=>"whether expression nodes are shared or distinct",
    "horizon"=>"number of requests in the episode",
    "request_index"=>"starting context in the catalogue request sequence",
    "operation"=>"requested product operation",
    "signature"=>"sign and degeneracy pattern of the metric",
    "family"=>"workload family",
    "capacity_plans"=>"number of plans the cache can retain",
    "eviction_exponent"=>"roulette eviction weight exponent",
    "frequency_slots"=>"frequency-table size",
    "draw_seed"=>"pseudorandom draw seed")

_technique_axis_meaning(key)=isempty(key) ? "no varying category" :
    key*" ("*get(_TECHNIQUE_AXIS_MEANING,key,"scenario parameter")*")"

const _CROSS_LIBRARY_LABELS=Dict("garamon_direct"=>"Garamon.jl direct",
    "garamon_workspace"=>"Garamon.jl workspace","garamon_packed"=>"Garamon.jl packed",
    "garamon_cpp"=>"Garamon C++","gal"=>"GAL","versor"=>"Versor","klein"=>"Klein",
    "gatl"=>"GATL","gafro"=>"gafro","grassmann_jl"=>"Grassmann.jl",
    "garamon_prepared"=>"Garamon.jl prepared")
const _CROSS_PRECISIONS=("Float16","Float32","Float64","BigFloat")

_cross_precision_label(case) = case["precision"]=="BigFloat" ?
    "BigFloat ("*string(case["bigfloat_bits"])*" bits)" : case["precision"]

function _technique_caption_text(rows,parameters,total;id="")
    coverage=string(length(rows))*" of "*string(total)
    if id=="E3"
        return coverage*" cases have qualified Float32 timings. Columns match the operand support "*
            "pattern and batch sizes. The top panels use the standard library routes and show median "*
            "warm ns per product. The full-support panel shows all libraries; the other panels "*
            "show the two Garamon references and the fastest measured external route for each size. "*
            "The bottom panels reuse the measured direct Garamon.jl time for the matching scenario "*
            "when available, and otherwise use the case's paired baseline. The dashed line marks equality. "*
            "Missing points have no qualified timing in this build."
    elseif id=="C3"
        return coverage*" planned cases have qualified timing data. "*
            "The horizontal axis gives the number of products in a batch. "*
            "The vertical axis gives median warm nanoseconds per product "*
            "(median batch time divided by batch size). "*
            (id=="C3" ? "Panels separate precisions and have independent vertical scales. " : "")*
            "Colors identify the library and "*
            "route. Missing points have no qualified timing in this build."
    elseif id in ("K4","K5")
        return coverage*" planned cases have qualified timing data. "*
            "The horizontal axis lists the enabled techniques. Each point is the median warm "*
            "time relative to the reference on the same input and seed. The dashed line "*
            "marks equal time. Panels distinguish the batch sizes"*
            (id=="K5" ? " and input support patterns" : "")*
            ", and colors identify dimensions. Points sharing a configuration come from different seeds."
    elseif id=="K6"
        cpp_count=count(r->!isnothing(_technique_cpp_ratio(r)),rows)
        return coverage*" planned cases have qualified timing data. Panels distinguish the operation "*
            "and the number of requested coefficients. Color identifies the execution route "*
            "and marker shape identifies the metric. "*
            "The same dimension and route can contain several seeds, metric signatures, input supports "*
            "and batch sizes. The dashed line marks equality with the same-input reference. "*
            (cpp_count>0 ? "The upper panels use direct sparse Garamon.jl; the lower panels use verified "*
                "Garamon C++ timings for "*string(cpp_count)*" matched cases." :
                "The panels use direct sparse Garamon.jl.")
    end
    color_key,marker_key=_technique_plot_axes(rows,parameters)
    cases=[parameters[r.case_id] for r in rows]
    unencoded=[key*"="*join(sort!(unique(string(get(case,key,"")) for case in cases);
        by=value->(isnothing(tryparse(Float64,value)),
            something(tryparse(Float64,value),0.0),value)),"/")
        for key in _TECHNIQUE_PLOT_AXES if key!=color_key && key!=marker_key &&
        length(unique(string(get(case,key,"")) for case in cases))>1]
    grouping=isempty(color_key) ?
        "The completed cases have no varying color category. " :
        "Color distinguishes "*_technique_axis_meaning(color_key)*". "
    grouping*=isempty(marker_key) ?
        "No second category is encoded by marker shape. " :
        "Marker shape distinguishes "*_technique_axis_meaning(marker_key)*". "
    cpp_count=count(r->!isnothing(_technique_cpp_ratio(r)),rows)
    caption="The horizontal axis is algebra dimension; "*coverage*
    " planned cases have qualified timing data. Each timed point is this route's "*
    "median warm time divided by standard Garamon.jl's median warm time "*
    "on the same input; a ratio below one means a faster warm execution. "*grouping*
    (isempty(unencoded) ? "" : "Other parameters varying among the completed cases but not encoded by color or marker are "*join(unencoded,", ")*"; points may overlap. ")*
    "Preparation, memory, and complete-episode costs are not shown in this panel."
    if cpp_count>0
        caption*=" The lower panel divides the same route's warm time by the "*
            "generated Garamon C++ reference time. "*string(cpp_count)*" of "*string(length(rows))*
            " plotted Julia cases have an oracle-validated C++ measurement for the same input, "*
            "dimension, metric, operation, and output."
    end
    replace(caption,"_"=>"\\_")
end

function _draw_ega3_calibration(cairo,rows,parameters,total,destination)
    colors=["#0072B2","#D55E00","#009E73","#88419D","#997300","#505F6D","#CC79A7","#00869B"]
    markers=[:circle,:rect,:diamond,:utriangle,:dtriangle,:pentagon,:cross,:star5]
    figure=cairo.Figure(size=(1440,940),fontsize=19)
    scenario(row)=parameters[row.case_id]["scenario"]
    horizon(row)=parameters[row.case_id]["horizon"]
    key(row)=(horizon(row),get(parameters[row.case_id],"seed",nothing),
        get(parameters[row.case_id],"precision","Float32"))
    ticks=([1,32,1024],["1","32","1024"])
    for (column,(pattern,title)) in enumerate((("full","3 × 3 occupied coordinates"),
            ("axis","1 × 1 occupied coordinates"),("staggered","2 × 2 occupied coordinates")))
        points=filter(r->get(parameters[r.case_id],"operand_pattern","full")==pattern,rows)
        direct=Dict(key(r)=>r.median_ns for r in points if scenario(r)=="garamon_direct")
        ratio(r)=haskey(direct,key(r)) && direct[key(r)]>0 ?
            r.median_ns/direct[key(r)] : r.time_ratio
        for (i,routes) in enumerate((_E3_CALIBRATION_ROUTES,_E3_OPTIMIZED_ROUTES))
            axis=cairo.Axis(figure[i,column];title=i==1 ? title : "",
                xlabel="Products per batch",ylabel=i==1 ? "Median warm ns / product" :
                    "Warm time / direct Garamon.jl",xscale=log2,yscale=log10,xticks=ticks)
            cairo.xlims!(axis,0.7,1450)
            measured=filter(r->scenario(r) in routes,points)
            if i==1 && pattern!="full"
                external=filter(r->scenario(r) ∉ ("garamon_direct","garamon_cpp"),measured)
                fastest=Set(scenario(argmin(r->r.median_ns,filter(r->horizon(r)==h,external)))
                    for h in unique(horizon.(external)))
                filter!(r->scenario(r) in ("garamon_direct","garamon_cpp") ||
                    scenario(r) in fastest,measured)
            end
            if isempty(measured)
                cairo.ylims!(axis,(i==1 ? (1,10) : (0.5,2))...)
                cairo.text!(axis,32,i==1 ? 3 : 1;text="Timing pending",align=(:center,:center))
                continue
            end
            if i==2
                lower,upper,_=_technique_ratio_limits((;time_ratio=ratio(r)) for r in measured)
                cairo.ylims!(axis,lower,upper)
                axis.yticks[]=_technique_ratio_ticks(lower,upper)
                cairo.hlines!(axis,[1.0];color=:black,linestyle=:dash)
            end
            for (j,route) in enumerate(routes)
                subset=sort(filter(r->scenario(r)==route,measured);by=horizon)
                isempty(subset) && continue
                values=i==1 ? [r.median_ns/horizon(r) for r in subset] : ratio.(subset)
                if length(subset)>1
                    cairo.lines!(axis,horizon.(subset),values;color=colors[j],linewidth=2)
                else
                    cairo.scatter!(axis,horizon.(subset),values;color=colors[j],marker=markers[j])
                end
            end
        end
    end
    cairo.Label(figure[0,1:3],"EGA3 Float32 calibration — "*string(length(rows))*"/"*string(total)*" qualified cases")
    for (i,routes) in enumerate((_E3_CALIBRATION_ROUTES,_E3_OPTIMIZED_ROUTES))
        cairo.Legend(figure[2+i,1:3],
            [cairo.LineElement(;color=colors[j],linewidth=2) for j in eachindex(routes)],
            [_CROSS_LIBRARY_LABELS[route] for route in routes];
            orientation=:horizontal,framevisible=false)
    end
    cairo.save(destination,figure)
    destination
end

function _draw_campaign_extension(cairo,id,rows,parameters,total,destination)
    id=="E3" && return _draw_ega3_calibration(cairo,rows,parameters,total,destination)
    colors=["#0072B2","#D55E00","#009E73","#88419D","#B58900","#505F6D"]
    cpp_rows=id=="K6" ? filter(r->!isnothing(_technique_cpp_ratio(r)),rows) : NamedTuple[]
    height=id=="K5" ? 1100 : !isempty(cpp_rows) ? 1360 : id in ("C3","K6") ? 760 : id=="K4" ? 700 : 525
    figure=cairo.Figure(size=(1200,height),fontsize=20)
    qualified=string(length(rows))*"/"*string(total)*" qualified cases"
    scenario(row)=parameters[row.case_id]["scenario"]
    horizon(row)=parameters[row.case_id]["horizon"]
    if id=="C3"
        precs=_CROSS_PRECISIONS
        order=("garamon_direct","garamon_workspace","garamon_packed","garamon_cpp")
        markers=[:circle,:rect,:diamond,:utriangle,:dtriangle,:pentagon]
        for (i,precision) in enumerate(precs)
            subset=filter(r->parameters[r.case_id]["precision"]==precision,rows)
            title=isempty(subset) ? precision : _cross_precision_label(parameters[first(subset).case_id])
            axis=cairo.Axis(figure[cld(i,2),mod1(i,2)];title,
                xlabel="Products per batch",ylabel="Median warm time (ns/product)",
                xscale=log2,yscale=log10,xticks=([1,32,1024],["1","32","1024"]))
            cairo.xlims!(axis,0.7,1450)
            if isempty(subset)
                cairo.ylims!(axis,1,10)
                cairo.text!(axis,32,3;text="Timing pending",align=(:center,:center))
            end
            for (j,route) in enumerate(order)
                points=sort(filter(r->scenario(r)==route,subset);by=horizon)
                isempty(points) && continue
                cairo.scatterlines!(axis,horizon.(points),
                    [r.median_ns/horizon(r) for r in points];
                    color=colors[j],marker=markers[j])
            end
        end
        cairo.Label(figure[0,1:2],"EGA3 — "*qualified;fontsize=22)
        measured=findall(route->any(r->scenario(r)==route,rows),collect(order))
        cairo.Legend(figure[1:cld(length(precs),2),3],
            [cairo.MarkerElement(;color=colors[j],marker=markers[j]) for j in measured],
            [_CROSS_LIBRARY_LABELS[order[j]] for j in measured],"Library and route";
            framevisible=false)
    elseif id=="K6"
        routes=("direct","dense","prepared","workspace","dense-workspace","xor")
        signatures=("positive","mixed","degenerate","pga","cga")
        markers=[:circle,:rect,:diamond,:utriangle,:dtriangle]
        labels=["Direct sparse","Direct dense","Prepared plan","Sparse workspace",
            "Dense workspace","XOR queries"]
        comparisons=[(rows,:time_ratio,"Julia reference")]
        isempty(cpp_rows) || push!(comparisons,(cpp_rows,:cpp_time_ratio,"Garamon C++"))
        for (block,(source,ratio,reference)) in enumerate(comparisons),
                (i,operation) in enumerate(("geometric","left")), (j,q) in enumerate((1,4,16))
            lower,upper,_=_technique_ratio_limits((;time_ratio=getproperty(r,ratio)) for r in source)
            axis=cairo.Axis(figure[2*(block-1)+i,j];
                title=(operation=="left" ? "Left contraction" : "Geometric product")*
                    " | "*string(q)*" coefficients",
                xlabel="Algebra dimension",ylabel=j==1 ? "Warm time / "*reference : "",
                yscale=log10,yticks=_technique_ratio_ticks(lower,upper),xscale=log2,
                xticks=([2,4,8,16,32,64,129],["2","4","8","16","32","64","129"]))
            cairo.hlines!(axis,[1.0];color=:black,linestyle=:dash)
            for (k,route) in enumerate(routes), (m,signature) in enumerate(signatures)
                points=filter(source) do row
                    p=parameters[row.case_id]
                    p["product_kind"]==operation && p["query_count"]==q && scenario(row)==route &&
                        get(p,"signature","mixed")==signature
                end
                isempty(points) && continue
                cairo.scatter!(axis,[r.dimension*2^(0.025*(k-3.5)) for r in points],
                    getproperty.(points,ratio);color=colors[k],marker=markers[m],markersize=7)
            end
            cairo.xlims!(axis,1.8,150)
            cairo.ylims!(axis,lower,upper)
        end
        cairo.Label(figure[0,1:3],qualified)
        cairo.Legend(figure[2*length(comparisons)+1,1:3],
            [cairo.LineElement(;color=colors[k],linewidth=2) for k in eachindex(routes)],
            labels;orientation=:horizontal,framevisible=false)
        cairo.Legend(figure[2*length(comparisons)+2,1:3],
            [cairo.MarkerElement(;color=:black,marker) for marker in markers],
            ["Euclidean","Mixed","Degenerate","3D PGA","3D CGA"];
            orientation=:horizontal,framevisible=false)
    else
        variants=["reference","D","W","R","G","DW","DR","DG","WR","WG","RG",
            "DWR","DWG","DRG","WRG","DWRG"]
        lower,upper,_=_technique_ratio_limits(rows)
        panels=id=="K5" ? [(h,c) for c in ("broad","localized") for h in (1,16)] :
            [(h,"original") for h in (1,32)]
        dimensions=id=="K5" ? sort!(unique(r.dimension for r in rows)) : (3,5,8)
        markers=[:circle,:rect,:diamond,:utriangle,:dtriangle,:pentagon,:cross]
        for (i,(batch,corpus)) in enumerate(panels)
            axis=cairo.Axis(figure[i,1];title=(id=="K5" ? uppercasefirst(corpus)*" | " : "")*
                "Batch of "*string(batch)*" — "*qualified,
                xlabel=i==length(panels) ? "Enabled techniques" : "",
                ylabel="Warm time / reference",yscale=log10,
                xticks=(eachindex(variants),[ "Ref."; variants[2:end]]),
                yticks=_technique_ratio_ticks(lower,upper),xgridvisible=false)
            cairo.hlines!(axis,[1.0];color=:black,linestyle=:dash)
            panel_rows=filter(r->horizon(r)==batch &&
                get(parameters[r.case_id],"corpus","original")==corpus,rows)
            for (j,n) in enumerate(dimensions)
                points=filter(r->r.dimension==n,panel_rows)
                isempty(points) && continue
                offset=length(dimensions)>1 ? 0.6*((j-1)/(length(dimensions)-1)-0.5) : 0.0
                x=[findfirst(==(scenario(r)),variants)+offset for r in points]
                cairo.scatter!(axis,x,getproperty.(points,:time_ratio);
                    color=colors[mod1(j,length(colors))],marker=markers[mod1(j,length(markers))],label="n = "*string(n))
            end
            cairo.xlims!(axis,0.5,length(variants)+0.5)
            cairo.ylims!(axis,lower,upper)
            !isempty(panel_rows) &&
                cairo.Legend(figure[i,2],axis,"Dimension";framevisible=false)
        end
    end
    cairo.save(destination,figure)
    destination
end

function _technique_plot_axes(rows,parameters)
    cases=[parameters[r.case_id] for r in rows]
    varying=[key for key in _TECHNIQUE_PLOT_AXES if
        2<=length(unique(string(get(case,key,"")) for case in cases))<=6]
    color_key=isempty(varying) ? "" : first(varying)
    color_count=isempty(color_key) ? 1 :
        length(unique(string(get(case,color_key,"")) for case in cases))
    marker_candidates=[key for key in varying if key!=color_key &&
        length(unique(string(get(case,key,"")) for case in cases))<=4 &&
        color_count*length(unique(string(get(case,key,"")) for case in cases))<=8]
    color_key,isempty(marker_candidates) ? "" : first(marker_candidates)
end

_technique_plot_value(parameters,id,key)=isempty(key) ? "" :
    string(get(parameters[id],key,""))

const _TECHNIQUE_PLOT_TITLES=Dict(
    "01"=>"Dense versus sparse complete product",
    "02"=>"Two direct sparse-vector entry points",
    "03"=>"Prepared versus direct wedge",
    "04"=>"Selected outputs of a three-factor product",
    "05"=>"Selected left-contraction coefficients",
    "06"=>"Selected geometric-product coefficients",
    "07"=>"Three-input selected-output join",
    "08"=>"Prepared versus direct vector product",
    "09"=>"Reused workspace versus direct vector product",
    "10"=>"LRU cache versus uncached products",
    "11"=>"Roulette cache versus uncached products",
    "12"=>"TinyLFU cache versus uncached products",
    "13"=>"SIEVE cache versus uncached products",
    "14"=>"Generated versus direct vector product",
    "15"=>"Known and untrained catalogue requests",
    "16"=>"Shared versus distinct expression graph")

function _technique_ratio_limits(rows;has_exclusions=false)
    ratios=[r.time_ratio for r in rows]
    all(ratio->isfinite(ratio) && ratio>0,ratios) ||
        error("a qualified technique ratio is not positive and finite")
    low=min(minimum(ratios),1.0)
    high=max(maximum(ratios),1.0)
    span=max(log10(high)-log10(low),0.4)
    pad=max(0.12span,0.08)
    lower=10.0^(log10(low)-pad)
    upper=10.0^(log10(high)+pad*(has_exclusions ? 1.8 : 1.0))
    exclusion_y=has_exclusions ? 10.0^(log10(high)+0.8pad) : nothing
    lower,upper,exclusion_y
end

function _technique_ratio_ticks(lower,upper)
    values=sort!([factor*10.0^exponent
        for exponent in floor(Int,log10(lower)):ceil(Int,log10(upper)),
            factor in (1.0,2.0,5.0)
        if lower<=factor*10.0^exponent<=upper])
    if length(values)>8
        values=filter(value->isapprox(log10(value),round(log10(value));atol=1e-9),
            values)
    end
    values,[string(round(value;sigdigits=3))*"×" for value in values]
end

const _ARTICLE_PLOT_RENDERER="cairo-standard-v2"

function _with_article_theme(f,cairo)
    # XKCDMakie's initialization changes Makie's global theme, including
    # its Cairo drawing hook. A reused process must explicitly disable it.
    cairo.with_theme(f,cairo.Theme(xkcd_enabled=false,
        fonts=(regular="TeX Gyre Heros",bold="TeX Gyre Heros Bold",
            italic="TeX Gyre Heros Italic",bold_italic="TeX Gyre Heros Bold Italic"),
        fontsize=18,backgroundcolor=:white))
end

function _render_technique_plot_loaded(cairo,args...;kwargs...)
    _with_article_theme(cairo) do
        _draw_technique_plot(cairo,args...;kwargs...)
    end
end

function _draw_technique_plot(cairo,row,rows,parameters,total,destination;
                                       budget_skips=NamedTuple[])
    isempty(rows) && error("no qualified technique cases to plot")
    row["id"] in ("E3","C3","K4","K5","K6") &&
        return _draw_campaign_extension(cairo,row["id"],rows,parameters,total,destination)
    lower,upper,exclusion_y=_technique_ratio_limits(rows;
        has_exclusions=!isempty(budget_skips))
    ratio_ticks=_technique_ratio_ticks(lower,upper)
    color_key,marker_key=_technique_plot_axes(rows,parameters)
    colored=isempty(color_key) ? [""] :
        sort!(unique(_technique_plot_value(parameters,r.case_id,color_key) for r in rows))
    marked=isempty(marker_key) ? [""] :
        sort!(unique(_technique_plot_value(parameters,r.case_id,marker_key) for r in rows))
    colors=["#0072B2","#D55E00","#009E73","#88419D","#B58900","#505F6D"]
    markers=[:circle,:rect,:diamond,:utriangle]
    cpp_rows=filter(r->!isnothing(_technique_cpp_ratio(r)),rows)
    figure=cairo.Figure(size=(1200,isempty(cpp_rows) ? 610 : 980),backgroundcolor=:white,fontsize=18)
    axis=cairo.Axis(figure[1,1],
        title=row["id"]*" "*get(_TECHNIQUE_PLOT_TITLES,row["id"],row["name"])*
            " — "*string(length(rows))*"/"*string(total)*" qualified cases",
        xlabel="Algebra dimension",ylabel="Warm time / same-input Garamon.jl baseline",
        yscale=log10,yticks=ratio_ticks,xticklabelsize=17,yticklabelsize=17,
        xlabelsize=19,ylabelsize=19,titlesize=20,
        xgridvisible=false,ygridvisible=true,
        ygridcolor=(:gray,0.16),topspinevisible=false,rightspinevisible=false)
    dimensions=sort!(unique(r.dimension for r in rows))
    length(dimensions)<=10 && (axis.xticks[]=dimensions)
    cpp_axis=if isempty(cpp_rows)
        nothing
    else
        cpp_lower,cpp_upper,_=_technique_ratio_limits((;time_ratio=r.cpp_time_ratio) for r in cpp_rows)
        comparison=cairo.Axis(figure[2,1],
            title=string(length(cpp_rows))*" cases with a same-input C++ reference",
            xlabel="Algebra dimension",ylabel="Warm time / Garamon C++",
            yscale=log10,yticks=_technique_ratio_ticks(cpp_lower,cpp_upper),
            xgridvisible=false,ygridcolor=(:gray,0.16),topspinevisible=false,rightspinevisible=false)
        length(dimensions)<=10 && (comparison.xticks[]=dimensions)
        cairo.hlines!(comparison,[1.0];color=:black,linestyle=:dash,linewidth=1.5)
        cairo.ylims!(comparison,cpp_lower,cpp_upper)
        cairo.linkxaxes!(axis,comparison)
        comparison
    end
    for (color_index,color_value) in enumerate(colored),
        (marker_index,marker_value) in enumerate(marked)
        points=filter(r->_technique_plot_value(parameters,r.case_id,color_key)==color_value &&
            _technique_plot_value(parameters,r.case_id,marker_key)==marker_value,rows)
        isempty(points) && continue
        color=colors[color_index]
        marker=markers[marker_index]
        label=isempty(color_key) ? "Qualified cases" :
            color_key*"="*color_value*
            (isempty(marker_key) ? "" : "; "*marker_key*"="*marker_value)
        # Small deterministic offsets expose points sharing a dimension.
        group_index=(color_index-1)*length(marked)+marker_index
        group_count=length(colored)*length(marked)
        offset=group_count==1 ? 0.0 : 0.24*((group_index-1)/(group_count-1)-0.5)
        cairo.scatter!(axis,[r.dimension+offset for r in points],
            [r.time_ratio for r in points];
            color,marker,markersize=11,strokecolor=:white,strokewidth=0.7,label)
        if !isnothing(cpp_axis)
            paired=filter(r->!isnothing(_technique_cpp_ratio(r)),points)
            isempty(paired) || cairo.scatter!(cpp_axis,[r.dimension+offset for r in paired],
                [r.cpp_time_ratio for r in paired];
                color,marker,markersize=11,strokecolor=:white,strokewidth=0.7)
        end
    end
    cairo.hlines!(axis,[1.0];color=:black,linestyle=:dash,linewidth=1.5)
    if any(r->r.time_ratio>10,rows)
        cairo.hlines!(axis,[10.0];color="#B52A2A",linestyle=:dot,linewidth=1.5)
    end
    if !isempty(budget_skips)
        cairo.scatter!(axis,[r.dimension for r in budget_skips],
            fill(exclusion_y,length(budget_skips));
            color="#B52A2A",marker=:xcross,markersize=15,
            label="Resource exclusion (no timing)")
    end
    cairo.ylims!(axis,lower,upper)
    cairo.Legend(figure[1,2],axis,"Scenario categories";
        tellheight=false,labelsize=17,titlesize=18,framevisible=false)
    note="Color: "*_technique_axis_meaning(color_key)*
        "; marker: "*_technique_axis_meaning(marker_key)*".\n"*
        "Horizontal offsets separate overlapping cases. Dashed line: equal time."
    any(r->r.time_ratio>10,rows) &&
        (note*=" Red dotted line: 10× review threshold.")
    !isempty(budget_skips) &&
        (note*=" Red crosses at the chart top: resource exclusions, not ratios.")
    cairo.Label(figure[isnothing(cpp_axis) ? 2 : 3,1:2],note;fontsize=16)
    cairo.save(destination,figure)
    destination
end

function _publish_technique_plot(row,rows,parameters,total,figure_root;
        budget_skips=NamedTuple[],cpp_note="")
    mkpath(figure_root)
    figure=joinpath(figure_root,"plot_technique_"*row["id"]*".pdf")
    @eval import CairoMakie
    cairo=Base.invokelatest(getfield,@__MODULE__,:CairoMakie)
    mktempdir() do temporary
        built=joinpath(temporary,"plot.pdf")
        Base.invokelatest(_render_technique_plot_loaded,cairo,row,rows,parameters,
            total,built;budget_skips)
        _publish_article_pdf(built,figure)
    end
    caption=joinpath(figure_root,"plot_technique_"*row["id"]*"_caption.tex")
    _publish_article_text(_technique_caption_text(rows,parameters,total;id=row["id"])*cpp_note,caption)
    pending=joinpath(figure_root,"plot_technique_"*row["id"]*"_pending.tex")
    isfile(pending) && rm(pending)
    figure,caption
end

function _article_cpp_coverage_note(row,config,archives,cases)
    isnothing(_cpp_reference_config(config)) && return ""
    unsupported=sort!(unique(c["dimension"] for c in cases
        if get(c,"dimension",0)>_CPP_REFERENCE_MAX_DIMENSION))
    notes=isempty(unsupported) ? String[] : ["The native Garamon C++ adapter does not support dimensions "*
        join(unsupported,", ")*" in this figure."]
    limits=String[]
    for root in unique(_cpp_reference_root(archive,row["id"]) for archive in archives)
        directory=joinpath(root,"budget-limits")
        isdir(directory) || continue
        for path in readdir(directory;join=true)
            occursin(r"^n\d+(?:-[a-z]+)?\.toml$",basename(path)) || continue
            status=get(TOML.parsefile(path),"status","")
            description=status=="too_slow" ? "warm-time cutoff" : "time limit"
            push!(limits,splitext(basename(path))[1]*" ("*description*")")
        end
    end
    isempty(limits) || push!(notes,"Garamon C++ comparisons stopped in "*join(unique(limits),", ")*
        ". Qualified pairs already collected in those groups are retained.")
    isempty(notes) ? "" : " "*join(notes," ")
end

function _refresh_technique_benchmark_article(row,config,archive;
        processed_root=_article_processed_techniques(),
        figure_root=_article_plotsdir("garamonbench","techniques","qualified"),
        compile_article::Bool=true,additional_archives=String[])
    rows,parameters=_technique_report_rows(row,config,archive)
    manifest=TOML.parsefile(joinpath(archive,"campaign.toml"))
    cases=_technique_archived_cases(config,manifest;archive)
    skipped_ids=_resume_budget_ids(archive,cases,manifest)
    budget_skips=[begin
        record=TOML.parsefile(joinpath(archive,"budget-skips",case_id(case)*".toml"))
        parameters[case_id(case)]=case
        (;case_id=case_id(case),dimension=get(case,"dimension",0),
          status=record["status"],kind=get(record,"kind","controller_rss"),
          observed_rss_bytes=get(record,"observed_rss_bytes","unmeasured"),
          limit_rss_bytes=get(record,"limit_rss_bytes","unmeasured"),
          signal=get(record,"signal",0),reason=record["reason"])
    end for case in cases if case_id(case) in skipped_ids]
    for extra in additional_archives
        extra_config=_technique_archive_config(extra)
        extra_manifest=TOML.parsefile(joinpath(extra,"campaign.toml"))
        extra_manifest["machine"]["sha256"]==manifest["machine"]["sha256"] ||
            error("refinement archive belongs to another machine: "*extra)
        extra_rows,extra_parameters=_technique_report_rows(row,extra_config,extra)
        append!(rows,extra_rows)
        merge!(parameters,extra_parameters)
        append!(cases,_technique_archived_cases(extra_config,extra_manifest;archive=extra))
    end
    isempty(rows) && return nothing
    signature=manifest["run_signature"]
    archive_id=first(bytes2hex(sha256(abspath(archive))),12)
    directory=joinpath(processed_root,row["id"],first(signature,12),archive_id)
    mkpath(directory)
    summary=joinpath(directory,"summary.csv")
    temporary,io=mktemp(directory);close(io)
    try
        write_csv(temporary,rows)
        Base.Filesystem.rename(temporary,summary)
    finally
        isfile(temporary) && rm(temporary)
    end
    _resume_write(joinpath(directory,"case_parameters.toml"),parameters)
    isempty(budget_skips) || write_csv(joinpath(directory,"budget_skips.csv"),budget_skips)
    cpp_note=_article_cpp_coverage_note(row,config,[archive;additional_archives],cases)
    figure,caption=_publish_technique_plot(row,rows,parameters,length(cases),
        figure_root;budget_skips,cpp_note)
    _resume_write(joinpath(directory,"provenance.toml"),Dict(
        "schema_version"=>1,"qualification"=>"isolated_completed_cases_oracle_and_baseline_passed",
        "technique"=>row["id"],"run_signature"=>signature,
        "mixed_source_revisions"=>get(manifest,"mixed_source_revisions",false),
        "execution_signatures"=>sort!(unique(r.execution_signature for r in rows)),
        "campaign_status"=>manifest["status"],"completed_cases"=>length(rows),
        "cpp_coverage_note"=>cpp_note,
        "budget_skipped_cases"=>length(budget_skips),
        "total_cases"=>length(cases),"summary_sha256"=>_resume_sha(summary),
        "parameters_sha256"=>_resume_sha(joinpath(directory,"case_parameters.toml")),
        "figure_sha256"=>_resume_sha(figure),
        "caption_sha256"=>_resume_sha(caption),
        "plot_renderer"=>_ARTICLE_PLOT_RENDERER,
        "figure_color_axis"=>_technique_plot_axes(rows,parameters)[1],
        "figure_marker_axis"=>_technique_plot_axes(rows,parameters)[2],
        "baseline_budget_ratio"=>10,"archive"=>abspath(archive)))
    if compile_article
        source=joinpath(dirname(@__DIR__),"papers","Garamon_research_article_2026-09-27_en.tex")
        _compile_bench_article(source,figure_root,
            _article_papersdir("garamonbench","techniques","qualified");processed_root)
    end
    (;summary_csv=summary,figure_pdf=figure,completed_cases=length(rows))
end

function _technique_csv_records(path;lines=readlines(path))
    function fields(line)
        result=String[]; buffer=IOBuffer(); quoted=false
        i=firstindex(line)
        while i<=lastindex(line)
            char=line[i]
            if char=='"'
                following=nextind(line,i)
                if quoted && following<=lastindex(line) && line[following]=='"'
                    write(buffer,'"');i=following
                else
                    quoted=!quoted
                end
            elseif char==',' && !quoted
                push!(result,String(take!(buffer)))
            else
                write(buffer,char)
            end
            i=nextind(line,i)
        end
        quoted && error("incomplete quoted CSV field in "*path)
        push!(result,String(take!(buffer)))
        result
    end
    isempty(lines) && error("empty retained report: "*path)
    header=fields(first(lines))
    [begin
        values=fields(line)
        length(values)==length(header) || error("retained CSV width changed: "*path)
        Dict(zip(header,values))
    end for line in lines[2:end]]
end

function _technique_archive_config(archive)
    path=joinpath(archive,"configuration.toml")
    isfile(path) || error("Archived benchmark configuration is missing: "*path)
    config=TOML.parsefile(path)
    manifest=TOML.parsefile(joinpath(archive,"campaign.toml"))
    haskey(manifest,"case_ids") || error("Archived case identities are missing: "*archive)
    _technique_archived_cases(config,manifest;archive)
    config
end

"""Locate old reports and raw campaigns, without traversing source snapshots,
case payloads, environments, or staging directories.
"""
function _article_recovery_index(output,processed_root,benchmark_root)
    reports=Dict{String,Vector{String}}()
    archives=Dict{String,Vector{String}}()
    visited=Set{String}()
    excluded=Set([".git","sources","revisions","environment","environments","cpp-reference",
        "cases","staging","unmeasured-attempts","_baselines","preflight","profiles","compiled","build"])
    roots=abspath.([processed_root,output,joinpath(benchmark_root,"data"),
        joinpath(benchmark_root,"gpu","data")])
    parent=dirname(abspath(output))
    basename(parent) in ("garamonbench","output-fallback") && push!(roots,parent)
    unique!(roots)
    for search_root in roots
        isdir(search_root) || continue
        for (directory,subdirs,files) in walkdir(realpath(search_root);
                onerror=exception->(@warn "Unreadable directory skipped during article recovery" exception))
            if directory in visited
                empty!(subdirs)
                continue
            end
            push!(visited,directory)
            filter!(name->!(name in excluded) &&
                !islink(joinpath(directory,name)),subdirs)
            if "provenance.toml" in files
                path=joinpath(directory,"provenance.toml")
                provenance=TOML.parsefile(path)
                id=get(provenance,"technique","")
                isempty(id) || push!(get!(reports,id,String[]),path)
            end
            if "campaign.toml" in files && "configuration.toml" in files
                push!(get!(archives,basename(directory),String[]),directory)
                empty!(subdirs)
            end
        end
    end
    (;reports,archives,roots)
end

function _recover_raw_technique_figure(row,archive_paths,processed_root,figure_root)
    candidates=NamedTuple[]
    for archive in archive_paths
        config=_technique_archive_config(archive)
        get(config["campaign"],"backend","")=="benchmarktools" &&
            config["campaign"]["condition"]=="isolated" || continue
        # Each technique has a particular adapter, strategy, and operation.
        # Do not substitute another benchmark family with the same directory name.
        cases=_technique_archived_cases(config,
            TOML.parsefile(joinpath(archive,"campaign.toml"));archive)
        expected=row["case"]
        all(case->all(get(case,key,nothing)==expected[key]
            for key in ("adapter","strategy","operation") if haskey(expected,key)),cases) ||
            continue
        manifest=TOML.parsefile(joinpath(archive,"campaign.toml"))
        archived_machine=get(get(manifest,"machine",Dict()),"machine_id_sha256",nothing)
        if !isnothing(archived_machine) &&
                archived_machine!=_resume_machine()["machine_id_sha256"]
            continue
        end
        rows,parameters=_technique_report_rows(row,config,archive)
        isempty(rows) && continue
        timings=Dict(r.case_id=>(r.median_ns,r.baseline_median_ns) for r in rows)
        push!(candidates,(;archive,config,timings,parameters,planned_ids=Set(case_id.(cases))))
    end
    isempty(candidates) && return nothing
    reference=first(candidates)
    all(c->c.timings==reference.timings && c.parameters==reference.parameters &&
        c.planned_ids==reference.planned_ids,candidates) ||
        error("Several different archived measurement sets exist for technique "*row["id"]*
            "; no set was chosen automatically: "*join(getproperty.(candidates,:archive),", "))
    println("Technique ",row["id"],": rebuilding from archived cases in ",reference.archive)
    _refresh_technique_benchmark_article(row,reference.config,reference.archive;
        processed_root,figure_root,compile_article=false)
end

struct MissingTechniqueMeasurements <: Exception
    id::String
    reason::String
end
Base.showerror(io::IO,error::MissingTechniqueMeasurements)=print(io,error.reason)

function _mark_technique_measurements_pending(row,figure_root)
    path=joinpath(figure_root,"plot_technique_"*row["id"]*"_pending.tex")
    _publish_article_text(
        "\\textbf{Timing measurements must be completed or repeated.} "*
        "The earlier curve is excluded because its numerical source could not be verified. "*
        "This technique remains in the benchmark campaign; no performance conclusion is "*
        "drawn until validated timing data are available.",path)
    removed=String[]
    for suffix in (".pdf","_caption.tex")
        stale=joinpath(figure_root,"plot_technique_"*row["id"]*suffix)
        if isfile(stale)
            rm(stale)
            push!(removed,stale)
        end
    end
    removed
end

"""Regenerate a retained plot from checksum-verified measurement data.
The old PDF hash identifies a preferred report, but a unique verified report
or raw campaign can recover a plot even when that derived PDF has changed.
"""
function _refresh_retained_technique_figure(row,processed_root,figure_root;
        report_paths=nothing,archive_paths=String[],searched_roots=String[])
    figure=joinpath(figure_root,"plot_technique_"*row["id"]*".pdf")
    pending=joinpath(figure_root,"plot_technique_"*row["id"]*"_pending.tex")
    digest=isfile(figure) ? _resume_sha(figure) : ""
    directory=joinpath(processed_root,row["id"])
    candidates=Pair{String,Any}[]
    paths=isnothing(report_paths) ? String[] : copy(report_paths)
    if isnothing(report_paths) && isdir(directory)
        for (root,_,files) in walkdir(directory)
            "provenance.toml" in files || continue
            push!(paths,joinpath(root,"provenance.toml"))
        end
    end
    isfile(figure) || isfile(pending) || !isempty(paths) || return nothing
    for path in unique(paths)
        provenance=TOML.parsefile(path)
        get(provenance,"technique","")==row["id"] &&
            get(provenance,"qualification","")==
                "isolated_completed_cases_oracle_and_baseline_passed" ||
            continue
        push!(candidates,path=>provenance)
    end
    exact=filter(p->!isempty(digest) && get(p.second,"figure_sha256","")==digest,candidates)
    if !isempty(exact)
        candidates=exact
    else
        # A PDF is derived output, not the source of the measured numbers.
        # Accept a unique report only after checking its actual data hashes.
        filter!(candidates) do pair
            path,provenance=pair
            all(isfile(joinpath(dirname(path),file)) &&
                _resume_sha(joinpath(dirname(path),file))==get(provenance,key,"")
                for (file,key) in (("summary.csv","summary_sha256"),
                    ("case_parameters.toml","parameters_sha256")))
        end
    end
    if isempty(candidates)
        recovered=_recover_raw_technique_figure(row,archive_paths,processed_root,figure_root)
        isnothing(recovered) || return recovered
        throw(MissingTechniqueMeasurements(row["id"],"Technique "*row["id"]*
            ": no verified measurement report or compatible raw campaign was found. "*
            "Search roots: "*join(searched_roots,", ")*"; reports: "*join(paths,", ")*"; raw archives: "*
            join(archive_paths,", ")*". The previous curve cannot be used as measured evidence."))
    end
    # Report schemas have gained columns over time. Compare the recorded
    # measurements and parameters, rather than treating a CSV layout change
    # as a different measurement set.
    identities=[begin
        path,provenance=pair
        parent=dirname(path)
        for (file,key) in (("summary.csv","summary_sha256"),
                ("case_parameters.toml","parameters_sha256"))
            _resume_sha(joinpath(parent,file))==provenance[key] ||
                error("retained report data changed: "*joinpath(parent,file))
        end
        timings=Dict(record["case_id"]=>(parse(Float64,record["median_ns"]),
            parse(Float64,record["baseline_median_ns"]))
            for record in _technique_csv_records(joinpath(parent,"summary.csv")))
        (;timings,parameters=TOML.parsefile(joinpath(parent,"case_parameters.toml")),
            total=provenance["total_cases"])
    end for pair in candidates]
    all(==(first(identities)),identities) ||
        error("Ambiguous measurement provenance for technique "*row["id"]*
            ": "*join(first.(candidates),", "))
    provenance_path,provenance=first(sort!(candidates;by=first))
    println("Technique ",row["id"],": rebuilding from verified report ",provenance_path)
    rows,parameters=_read_verified_technique_report(row["id"],provenance_path,provenance)
    summary=joinpath(dirname(provenance_path),"summary.csv")
    skips=NamedTuple[]
    skip_count=get(provenance,"budget_skipped_cases",0)
    if skip_count>0
        skip_file=joinpath(dirname(provenance_path),"budget_skips.csv")
        for record in _technique_csv_records(skip_file)
            id=record["case_id"]
            haskey(parameters,id) && case_id(parameters[id])==id ||
                error("retained resource exclusion has no verified case")
            push!(skips,(;case_id=id,dimension=Int(parameters[id]["dimension"])))
        end
        length(skips)==skip_count || error("retained resource exclusion count differs")
    end
    figure,caption=_publish_technique_plot(row,rows,parameters,
        provenance["total_cases"],figure_root;budget_skips=skips,
        cpp_note=get(provenance,"cpp_coverage_note",""))
    merge!(provenance,Dict(
        "figure_sha256"=>_resume_sha(figure),"caption_sha256"=>_resume_sha(caption),
        "plot_renderer"=>_ARTICLE_PLOT_RENDERER,
        "figure_color_axis"=>_technique_plot_axes(rows,parameters)[1],
        "figure_marker_axis"=>_technique_plot_axes(rows,parameters)[2]))
    _resume_write(provenance_path,provenance)
    (;summary_csv=summary,figure_pdf=figure,completed_cases=length(rows))
end

function _read_verified_technique_report(technique,provenance_path,provenance)
    provenance["technique"]==technique &&
        provenance["qualification"]=="isolated_completed_cases_oracle_and_baseline_passed" ||
        error("unqualified retained report for technique "*technique)
    summary=joinpath(dirname(provenance_path),"summary.csv")
    parameter_file=joinpath(dirname(provenance_path),"case_parameters.toml")
    summary_bytes=read(summary)
    parameter_bytes=read(parameter_file)
    bytes2hex(sha256(summary_bytes))==provenance["summary_sha256"] ||
        error("retained summary changed for technique "*technique)
    bytes2hex(sha256(parameter_bytes))==provenance["parameters_sha256"] ||
        error("retained case parameters changed for technique "*technique)
    parameters=TOML.parse(String(parameter_bytes))
    rows=[begin
        id=record["case_id"]
        record["technique"]==technique && record["condition"]=="isolated" ||
            error("retained case qualification differs")
        haskey(parameters,id) && case_id(parameters[id])==id ||
            error("retained case identity differs")
        dimension=parse(Int,record["dimension"])
        dimension==get(parameters[id],"dimension",0) ||
            error("retained dimension differs")
        ratio=parse(Float64,record["time_ratio"])
        candidate=parse(Float64,record["median_ns"])
        baseline=parse(Float64,record["baseline_median_ns"])
        isfinite(ratio) && ratio>0 && baseline>0 &&
            isapprox(ratio,candidate/baseline;rtol=1e-12) ||
            error("retained paired timing ratio differs")
        cpp=tryparse(Float64,get(record,"cpp_baseline_median_ns",""))
        cpp_ratio=tryparse(Float64,get(record,"cpp_time_ratio",""))
        (isnothing(cpp) && isnothing(cpp_ratio) ||
            !isnothing(cpp) && isfinite(cpp) && cpp>0 &&
            !isnothing(cpp_ratio) && cpp_ratio>0 &&
            isapprox(cpp_ratio,candidate/cpp;rtol=1e-12)) ||
            error("retained C++ timing ratio differs")
        (;case_id=id,dimension,median_ns=candidate,time_ratio=ratio,
          cpp_baseline_median_ns=cpp,cpp_time_ratio=cpp_ratio,over_baseline_budget=ratio>10)
    end for record in _technique_csv_records(summary;lines=readlines(IOBuffer(summary_bytes)))]
    0<length(rows)==provenance["completed_cases"]<=provenance["total_cases"] &&
        length(unique(r.case_id for r in rows))==length(rows) ||
        error("retained completed case count differs")
    rows,parameters
end

"""Rebuild all visible article figures from validated archived cases or their
verified retained reports, without running an experiment.
"""
function refresh_technique_article(output;ids=String[],
        processed_root=_article_processed_techniques(),
        figure_root=_article_plotsdir("garamonbench","techniques","qualified"),
        paper_root=_article_papersdir("garamonbench","techniques","qualified"),
        publish_canonical::Bool=true,exclude_ids=String[],progressive=false)
    exclude_ids=union(_PARKED_TECHNIQUES,exclude_ids)
    root=dirname(@__DIR__)
    rows=technique_smoke_plan(;benchmark_root=root)
    requested=Set(ids)
    isempty(requested) || issubset(requested,Set(row["id"] for row in rows)) ||
        error("unknown technique ID")
    selected=isempty(requested) ? rows : filter(row->row["id"] in requested,rows)
    filter!(row->row["id"] ∉ exclude_ids,selected)
    recovery=_article_recovery_index(output,processed_root,root)
    refreshed=NamedTuple[]
    pending_measurements=NamedTuple[]
    for row in selected
        archive=joinpath(abspath(output),"benchmark",row["id"])
        extensions=progressive ? _refinement_archives(output,row["id"]) : String[]
        archives=filter(path->isfile(joinpath(path,"campaign.toml")),[archive; extensions])
        isempty(archives) && continue
        archive=first(archives)
        result=try
            config=_technique_archive_config(archive)
            _refresh_technique_benchmark_article(row,config,archive;
                processed_root,figure_root,compile_article=false,additional_archives=archives[2:end])
        catch exception
            (!progressive || exception isa InterruptException) && rethrow()
            @warn "Campaign evidence could not be rebuilt" id=row["id"] reason=failure_message(exception)
            nothing
        end
        if !isnothing(result)
            println("Technique ",row["id"],": rebuilt ",result.completed_cases,
                " archived cases from ",archive)
            push!(refreshed,(;id=row["id"],result...))
        end
    end
    updated=Set(result.id for result in refreshed)
    # Figures can outlive the campaign that generated them. LaTeX must never
    # silently include such a file without regenerating its plot and caption.
    for row in rows
        row["id"] in exclude_ids && continue
        row["id"] in updated && continue
        result=try
            _refresh_retained_technique_figure(row,processed_root,figure_root;
                report_paths=get(recovery.reports,row["id"],String[]),
                archive_paths=get(recovery.archives,row["id"],String[]),
                searched_roots=recovery.roots)
        catch exception
            exception isa InterruptException && rethrow()
            (progressive || exception isa MissingTechniqueMeasurements) || rethrow()
            removed=_mark_technique_measurements_pending(row,figure_root)
            reason=exception isa MissingTechniqueMeasurements ? exception.reason : failure_message(exception)
            push!(pending_measurements,(;id=row["id"],reason))
            @warn "Timing measurements are required; legacy curves are not used" id=row["id"] removed reason
            continue
        end
        isnothing(result) || push!(refreshed,(;id=row["id"],result...))
    end
    source=joinpath(root,"papers","Garamon_research_article_2026-09-27_en.tex")
    for result in refreshed
        path=joinpath(dirname(result.summary_csv),"provenance.toml")
        if progressive
            recovery.reports[result.id]=[path]
        else
            push!(get!(recovery.reports,result.id,String[]),path)
        end
    end
    foreach(id->delete!(recovery.reports,id),exclude_ids)
    pdf=_compile_bench_article(source,figure_root,paper_root;
        publish_canonical,processed_root,summary_report_paths=recovery.reports,exclude_ids,
        cold_root=progressive ? joinpath(output,"cold") : nothing)
    (;article_pdf=pdf,figures=refreshed,pending_measurements)
end

function _bench_summary(config,benchmark_output,destination)
    rows=NamedTuple[]
    for case in expand_cases(config)
        sample_file=joinpath(benchmark_output,"cases",case_id(case),"samples.csv")
        times=_bench_warm_times(sample_file)
        length(times)==config["limits"]["samples"] ||
            error("incomplete sample count for "*case["strategy"])
        push!(rows,(case_id=case_id(case),library=case["strategy"],
            dimension=case["dimension"],horizon=case["horizon"],seed=case["seed"],
            condition=config["campaign"]["condition"],samples=length(times),
            median_ns=median(times),q25_ns=quantile(times,0.25),
            q75_ns=quantile(times,0.75),min_ns=minimum(times),max_ns=maximum(times)))
    end
    path=joinpath(destination,"summary.csv")
    temporary=path*".tmp-"*string(uuid4())
    try
        write_csv(temporary,rows)
        if isfile(path)
            read(path)==read(temporary) || error("completed summary differs from raw samples")
        else
            mv(temporary,path)
        end
    finally
        isfile(temporary) && rm(temporary)
    end
    path,rows
end

function _report_rows(path)
    lines=readlines(path)
    isempty(lines) && error("empty summary CSV")
    header=split(first(lines),',')
    required=("library","dimension","horizon","median_ns","condition")
    all(in(header),required) || error("summary CSV schema changed")
    [Dict(zip(header,split(line,','))) for line in lines[2:end]]
end

function _bench_completed_rows(config,benchmark_output)
    rows=Dict{String,String}[]
    for case in expand_cases(config)
        directory=joinpath(benchmark_output,"cases",case_id(case))
        isfile(joinpath(directory,"completion.toml")) || continue
        times=_bench_warm_times(joinpath(directory,"samples.csv"))
        length(times)==config["limits"]["samples"] ||
            error("incomplete warm samples for "*case["strategy"])
        push!(rows,Dict("library"=>case["strategy"],
            "dimension"=>string(case["dimension"]),"horizon"=>string(case["horizon"]),
            "median_ns"=>string(median(times)),
            "condition"=>config["campaign"]["condition"]))
    end
    rows
end

function _render_bench_plot_loaded(cairo,args...;kwargs...)
    _with_article_theme(cairo) do
        _draw_bench_plot(cairo,args...;kwargs...)
    end
end

function _draw_bench_plot(cairo,rows,plot_pdf)
    1<=length(rows)<=3 || error("EGA3 library chart requires 1–3 validated cases")
    all(row["dimension"]=="3" && row["horizon"]=="1024" for row in rows) ||
        error("EGA3 library chart received a different grid")
    names=Dict("garamon_packed"=>"Garamon.jl", "gal"=>"GAL", "versor"=>"Versor")
    all(haskey(names,row["library"]) for row in rows) || error("unknown EGA3 library")
    length(unique(row["library"] for row in rows))==length(rows) ||
        error("duplicate EGA3 library")
    labels=[names[row["library"]] for row in rows]
    medians=[parse(Float64,row["median_ns"])/1e3 for row in rows]
    figure=cairo.Figure(size=(800,460),backgroundcolor=:white,fontsize=18)
    axis=cairo.Axis(figure[1,1],
        title="EGA3: 1,024 products ("*string(length(rows))*"/3 validated routes)",
        xlabel="Median time per batch (microseconds)",
        yticks=(1:length(rows),labels),ygridvisible=false,xgridvisible=true,
        topspinevisible=false,rightspinevisible=false)
    cairo.barplot!(axis,1:length(rows),medians;direction=:x,
        color=["#0072B2","#D55E00","#009E73"][1:length(rows)])
    cairo.xlims!(axis,0,maximum(medians)*1.27)
    cairo.ylims!(axis,0.5,length(rows)+0.5)
    for (index,value) in enumerate(medians)
        cairo.text!(axis,value+maximum(medians)*0.02,index;
            text=string(round(value;digits=2)),align=(:left,:center),fontsize=20)
    end
    cairo.save(plot_pdf,figure)
    isfile(plot_pdf) && filesize(plot_pdf)>0 || error("Makie did not produce a PDF")
    plot_pdf
end

function _render_preflight_card_loaded(cairo,args...;kwargs...)
    _with_article_theme(cairo) do
        _draw_preflight_card(cairo,args...;kwargs...)
    end
end

function _draw_preflight_card(cairo,row,plot_pdf)
    case=row["case"]
    figure=cairo.Figure(size=(840,240),backgroundcolor=:white,fontsize=18)
    axis=cairo.Axis(figure[1,1],
        title="Preflight validation — "*row["id"]*" "*row["name"])
    cairo.hidedecorations!(axis)
    cairo.hidespines!(axis)
    cairo.xlims!(axis,0,1)
    cairo.ylims!(axis,0,1)
    details=join((string(key)*"="*string(case[key]) for key in
        ("dimension","signature","horizon","operation","mode")
        if haskey(case,key)),"   ")
    cairo.text!(axis,0.05,0.72;
        text="Independent oracle: passed",fontsize=25,align=(:left,:center),
        color="#164A6E")
    cairo.text!(axis,0.05,0.45;
        text=details,fontsize=18,align=(:left,:center))
    cairo.text!(axis,0.05,0.17;
        text="One representative case. No timing or speed ranking.",
        fontsize=17,align=(:left,:center),color="#505F6D")
    cairo.save(plot_pdf,figure)
    isfile(plot_pdf) && filesize(plot_pdf)>0 || error("preflight card was not rendered")
    plot_pdf
end

"""Display oracle coverage beside the method while performance is pending."""
function _refresh_technique_preflight_article(row,preflight)
    technique_smoke_evidence(row,preflight)
    figure_dir=_article_plotsdir("garamonbench","techniques","preflight")
    paper_dir=_article_papersdir("garamonbench","techniques","preflight")
    figure=joinpath(figure_dir,"preflight_technique_"*row["id"]*".pdf")
    mkpath(figure_dir)
    @eval import CairoMakie
    cairo=Base.invokelatest(getfield,@__MODULE__,:CairoMakie)
    Base.invokelatest(_render_preflight_card_loaded,cairo,row,figure)
    source=joinpath(dirname(@__DIR__),"papers",
        "Garamon_research_article_2026-09-27_en.tex")
    _compile_bench_article(source,figure_dir,paper_dir)
end

function _render_bench_plot(rows::AbstractVector,plot_pdf)
    mkpath(dirname(plot_pdf))
    @eval import CairoMakie
    cairo=Base.invokelatest(getfield,@__MODULE__,:CairoMakie)
    Base.invokelatest(_render_bench_plot_loaded,cairo,rows,plot_pdf)
end

_render_bench_plot(summary_csv::AbstractString,plot_pdf)=
    _render_bench_plot(_report_rows(summary_csv),plot_pdf)

function _publish_article_pdf(source,destination)
    mkpath(dirname(destination))
    temporary,io=mktemp(dirname(destination))
    close(io)
    try
        cp(source,temporary;force=true)
        # libuv rename publishes the complete PDF in one filesystem operation.
        Base.Filesystem.rename(temporary,destination)
    finally
        isfile(temporary) && rm(temporary)
    end
    destination
end

function _publish_article_text(content,destination)
    mkpath(dirname(destination))
    temporary,io=mktemp(dirname(destination))
    try
        write(io,content)
        close(io)
        Base.Filesystem.rename(temporary,destination)
    finally
        isopen(io) && close(io)
        isfile(temporary) && rm(temporary)
    end
    destination
end

function _compile_bench_article(tex_source,plot_dir,paper_dir;
    publish_canonical::Bool=true,processed_root=_article_processed_techniques(),
    summary_report_paths=nothing,exclude_ids=String[],cold_root=nothing)
    exclude_ids=union(_PARKED_TECHNIQUES,exclude_ids)
    compiler=Sys.which("latexmk")
    isnothing(compiler) && error("latexmk is required to compile the article after benchmarking")
    tex_source=abspath(tex_source)
    plot_dir=abspath(plot_dir)
    paper_dir=abspath(paper_dir)
    isfile(tex_source) || error("Garamon article source is missing")
    mkpath(paper_dir)
    pdf=joinpath(paper_dir,splitext(basename(tex_source))[1]*".pdf")
    mktempdir() do auxiliary
        isolated_output=joinpath(auxiliary,"pdf")
        mkpath(isolated_output)
        staged_source=joinpath(auxiliary,basename(tex_source))
        cp(tex_source,staged_source)
        open(joinpath(auxiliary,"article_campaign_scope.tex"),"w") do io
            for id in exclude_ids
                println(io,raw"\expandafter\def\csname parkedarticleplot",id,raw"\endcsname{}")
            end
        end
        isnothing(cold_root) || _write_cold_article_summary(auxiliary,cold_root;exclude_ids)
        preflight=_article_plotsdir("garamonbench","techniques","preflight")
        qualified=_article_plotsdir("garamonbench","techniques","qualified")
        figure_roots=(plot_dir,qualified,preflight,dirname(tex_source))
        if occursin(raw"\InputIfFileExists{article_performance_summary.tex}",read(staged_source,String))
            _stage_article_performance_summary(auxiliary,figure_roots,processed_root;
                report_paths=summary_report_paths,exclude_ids)
        end
        texinputs=join((auxiliary,figure_roots...),':')*":"
        command=Cmd(`$compiler -pdf -silent -interaction=nonstopmode -halt-on-error -auxdir=$auxiliary -outdir=$isolated_output $staged_source`;
            dir=auxiliary)
        logfile=joinpath(auxiliary,"latexmk.log")
        open(logfile,"w") do io
            try
                run(pipeline(addenv(command,"TEXINPUTS"=>texinputs);
                    stdout=io,stderr=io))
            catch
                lines=readlines(logfile)
                latex_log=joinpath(auxiliary,splitext(basename(tex_source))[1]*".log")
                if isfile(latex_log)
                    detail=readlines(latex_log)
                    failure=findfirst(line->startswith(line,"!"),detail)
                    isnothing(failure) || append!(lines,detail[failure:min(failure+5,length(detail))])
                end
                error("LaTeX compilation failed: "*join(last(lines,min(25,length(lines))),"\n"))
            end
        end
        built=joinpath(isolated_output,basename(pdf))
        isfile(built) && filesize(built)>0 || error("LaTeX did not produce the article PDF")
        fonts_tool=Sys.which("pdffonts")
        if !isnothing(fonts_tool) &&
                occursin("xkcd",lowercase(read(`$fonts_tool $built`,String)))
            error("The rebuilt article still contains an XKCD figure. Publication stopped; the existing PDF and measurement data were kept.")
        end
        _publish_article_pdf(built,pdf)
        canonical=joinpath(dirname(tex_source),basename(pdf))
        publish_canonical && abspath(pdf)!=abspath(canonical) &&
            _publish_article_pdf(built,canonical)
    end
    pdf
end
