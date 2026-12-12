pushfirst!(LOAD_PATH,get(ENV,"GARAMON_JULIA_ROOT",
    joinpath(homedir(),".julia","dev","Garamon")))
using Garamon, GaramonBench, Random, SHA

# Independent full enumeration supplies the requested coefficients.
function followup_product_terms(left,right,diagonal,operation)
    coefficients=Dict{BigInt,Int}()
    for (a,x) in left, (b,y) in right
        mask=xor(a,b)
        operation==:left && (a&b)!=a && continue
        rows=[i for i in eachindex(diagonal) if isodd(a>>(i-1))]
        cols=[i for i in eachindex(diagonal) if isodd(b>>(i-1))]
        sign=isodd(count(i>j for i in rows for j in cols)) ? -1 : 1
        metric_factor=prod(i->diagonal[i],intersect(rows,cols);init=1)
        coefficients[mask]=get(coefficients,mask,0)+sign*metric_factor*x*y
    end
    coefficients
end

function followup_product_generate(case,dir,rng)
    n,horizon,budget=case["dimension"],case["horizon"],case["support"]
    operation=Symbol(case["product_kind"])
    signature=get(case,"signature","mixed")
    diagonal=if signature=="pga"
        n==4 || error("Euclidean 3D PGA requires four basis directions")
        [0,1,1,1]
    elseif signature=="cga"
        n==5 || error("Euclidean 3D CGA requires five basis directions")
        [1,1,1,1,-1]
    elseif signature=="positive"
        ones(Int,n)
    elseif signature in ("mixed","degenerate")
        [signature=="degenerate" && i%4==0 ? 0 : isodd(i) ? 1 : -1 for i in 1:n]
    else
        error("unknown product metric signature: "*signature)
    end
    bit(i)=big(1)<<(i-1)
    if operation==:left
        directions=randperm(rng,n)[1:min(n,budget)]
        left=bit.(directions)
        # Always include one occupied left direction in each right bivector.
        right_pool=sort!(unique([bit(i)|bit(j) for i in directions for j in 1:n if i!=j]))
        budget<=length(right_pool) || error("support budget exceeds available right bivectors")
        right=shuffle!(rng,right_pool)[1:budget]
    else
        budget<=sum(g->binomial(n,g),1:min(4,n)) ||
            error("support budget exceeds available non-scalar blades")
        make_mask()=sum(bit(i) for i in randperm(rng,n)[1:rand(rng,1:min(4,n))])
        left=BigInt[]
        right=BigInt[]
        for masks in (left,right)
            while length(masks)<budget
                mask=make_mask()
                mask in masks || push!(masks,mask)
            end
        end
    end
    requests=[(Dict(mask=>rand(rng,1:3) for mask in left),
               Dict(mask=>rand(rng,1:3) for mask in right)) for _ in 1:horizon]
    reference=[followup_product_terms(a,b,diagonal,operation) for (a,b) in requests]
    reachable=shuffle!(rng,sort!(collect(keys(first(reference)))))
    requested=case["query_count"]
    mask_count=big(1)<<n
    requested<=mask_count || error("requested more coefficients than there are blade masks")
    targets=reachable[1:min(requested,length(reachable))]
    # Keep the requested output size fixed, including exact-zero queries when
    # the structural support of the contraction is smaller than the budget.
    while length(targets)<requested
        mask=big(length(targets))
        while mask in targets
            mask+=1
        end
        if mask>=mask_count
            mask=big(0)
            while mask in targets
                mask+=1
            end
        end
        push!(targets,mask)
    end
    expected=[get(result,mask,0) for mask in targets,result in reference]
    (;n,horizon,diagonal,operation,requests,targets,expected)
end

function followup_product_prepare(f,scenario)
    storage=scenario in ("dense","dense-workspace") ? :dense : :sparse
    ga=algebra(f.diagonal.*[i==j for i in 1:f.n,j in 1:f.n])
    inputs=[map(terms->multivector(ga,Dict(mask=>Float64(x) for (mask,x) in terms);
                                  storage),request) for request in f.requests]
    plan=scenario in ("prepared","workspace","dense-workspace") ?
        prepare_product(inputs[1]...;operation=f.operation) : nothing
    workspace=scenario in ("workspace","dense-workspace") ?
        ProductWorkspace(plan,inputs[1]...) : nothing
    positions=isnothing(workspace) ? Int[] :
        [something(findfirst(==(mask),plan.output_masks),0) for mask in f.targets]
    indices=[[i for i in 1:f.n if isodd(mask>>(i-1))] for mask in f.targets]
    (;f,scenario,inputs,plan,workspace,positions,indices)
end

function followup_product_execute(state)
    f=state.f
    output=Matrix{Float64}(undef,size(f.expected))
    for (column,(a,b)) in enumerate(state.inputs)
        if state.scenario=="xor"
            for (row,indices) in enumerate(state.indices)
                output[row,column]=product_coefficient(a,b,indices;operation=f.operation)
            end
        elseif !isnothing(state.workspace)
            values=run_product_values!(state.workspace,a,b)
            for (row,index) in enumerate(state.positions)
                output[row,column]=iszero(index) ? 0.0 : values[index]
            end
        else
            value=if !isnothing(state.plan)
                run_product(state.plan,a,b)
            elseif f.operation==:left
                left_contraction(a,b)
            else
                geometric_product(a,b)
            end
            for (row,mask) in enumerate(f.targets)
                output[row,column]=coefficient_mask(value,mask)
            end
        end
    end
    output
end

register_adapter!(BenchmarkAdapter(
    name="garamon_product_followup",
    generate=followup_product_generate,
    prepare=(fixture,case,dir)->followup_product_prepare(fixture,case["scenario"]),
    execute=followup_product_execute,
    oracle=(state,result)->result==state.f.expected,
    baseline_prepare=state->followup_product_prepare(state.f,"direct"),
    baseline_execute=followup_product_execute,
    baseline_name="Garamon.jl direct sparse product and selected extraction",
    baseline_scenario=(state,case)->Dict(key=>case[key] for key in
        ("dimension","support","query_count","product_kind","horizon","seed",
         ("signature" in keys(case) && case["signature"]!="mixed" ? ("signature",) : ())...)),
    baseline_output_identity=result->bytes2hex(sha256(join(Int64.(vec(result)),","))),
    contract="same owned selected coefficients of a geometric product or left contraction");
    replace=true)
