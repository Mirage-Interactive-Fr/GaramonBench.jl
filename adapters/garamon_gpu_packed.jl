# Loaded explicitly by the resumable controller under the pinned gpu/ project.
# The target's integer word oracle is independent of CPU and CUDA kernels.
using GaramonBench, CUDA, Garamon

const GB_GPU_TARGET=get(ENV,"GARAMON_JULIA_ROOT",joinpath(homedir(),".julia","dev","Garamon"))
include(joinpath(GB_GPU_TARGET,"perf","gpu_packed_compare.jl"))

function gb_gpu_case(case)
    n=case["dimension"]
    family=Symbol(case["family"])
    signature=Symbol(case["signature"])
    horizon=case["horizon"]
    strategy=case["strategy"]
    n isa Integer && 2<=n<=128 || error("GPU packed preflight dimension outside UInt128 domain")
    family in (:low_rank_high_grade,:higher_rank) || error("unsupported GPU fixture family")
    signature in (:positive,:mixed,:degenerate) || error("unsupported GPU fixture signature")
    horizon isa Integer && 1<=horizon<=8192 || error("GPU packed preflight horizon budget")
    strategy in ("cpu_packed","gpu_host_owned","gpu_complete","gpu_complete_pinned") ||
        error("unsupported GPU packed route")
    strategy!="cpu_packed" && !CUDA.functional() &&
        error("GPU route unavailable: CUDA.functional() is false")
    compact_fixture(n,family,signature)
end

GaramonBench.register_adapter!(GaramonBench.BenchmarkAdapter(
    name="gpu_packed_exact",
    contract="same diagonal-metric packed plan and ordered Float64 host-owned output; independent Int64 word oracle",
    generate=(case,directory,rng)->gb_gpu_case(case),
    build=(fixture,case,directory)->(;fixture,batch=gpu_make_batch(fixture,case["horizon"])),
    prepare=(built,case,directory)->begin
        resident=case["strategy"]=="gpu_host_owned" ?
            gpu_resident_batch(built.batch;max_bytes=512<<20) : nothing
        (;built...,resident,strategy=case["strategy"],horizon=case["horizon"])
    end,
    execute=state->begin
        state.strategy=="gpu_host_owned" && return gpu_owned_matrix(state.resident)
        state.strategy=="gpu_complete" && return gpu_complete_matrix(state.batch;max_bytes=512<<20)
        state.strategy=="gpu_complete_pinned" &&
            return gpu_complete_matrix_pinned(state.batch;max_bytes=512<<20,max_host_bytes=512<<20)
        run_packed_batch(state.batch)
    end,
    baseline_execute=state->begin
        fixture=state.fixture
        masks=state.batch.plan.output_masks
        output=Matrix{Float64}(undef,length(masks),state.horizon)
        for column in 1:state.horizon
            result=geometric_product(fixture.inputs[mod1(column,4)]...)
            for (row,mask) in enumerate(masks)
                output[row,column]=coefficient_mask(result,mask)
            end
        end
        output
    end,
    baseline_name="garamon_julia_direct_geometric_product_batch",
    oracle=(state,result)->gpu_exact_oracle(
        state.fixture,state.batch,result,state.horizon),
    cleanup=state->begin
        state.resident===nothing || CUDA.synchronize()
        nothing
    end,
    diagnostics=(state,case,directory)->begin
        state.strategy=="cpu_packed" && return Dict("status"=>"not_applicable_cpu_route")
        state.strategy=="gpu_host_owned" ||
            return Dict("status"=>"complete_gpu_transfer_timed","host_output"=>
                (state.strategy=="gpu_complete_pinned" ? "pinned" : "pageable"))
        free_before=CUDA.free_memory()
        phases=(
            ("device_kernel_reused_output",()->gpu_run!(state.resident)),
            ("resident_to_host_owned",()->gpu_owned_matrix(state.resident)),
            ("complete_episode",()->gpu_complete_matrix(state.batch;max_bytes=512<<20)))
        records=Dict{String,Any}[]
        for (phase,operation) in phases
            file=joinpath(directory,"gpu-"*phase*".txt")
            before=CUDA.free_memory()
            trace_status="captured"
            open(file,"w") do io
                try
                    profile=CUDA.@profile trace=true operation()
                    show(io,MIME"text/plain"(),profile)
                    println(io)
                catch exception
                    exception isa InterruptException && rethrow()
                    trace_status="profiler_unavailable"
                    println(io,sprint(showerror,exception))
                end
            end
            after=CUDA.free_memory()
            observed=phase=="device_kernel_reused_output" ?
                Array(gpu_run!(state.resident)) : operation()
            gpu_exact_oracle(state.fixture,state.batch,observed,state.horizon) ||
                error("GPU diagnostic phase failed independent oracle: "*phase)
            push!(records,Dict("phase"=>phase,"trace"=>basename(file),
                "trace_status"=>trace_status,
                "free_vram_before_bytes"=>before,"free_vram_after_bytes"=>after,
                "free_vram_semantics"=>"snapshots; not a peak allocation metric"))
        end
        Dict("status"=>all(r->r["trace_status"]=="captured",records) ?
                "captured_and_oracle_checked" : "oracle_checked_with_incomplete_traces",
            "profiler"=>"CUDA.@profile_CUPTI",
            "free_vram_before_diagnostics_bytes"=>free_before,
            "free_vram_after_diagnostics_bytes"=>CUDA.free_memory(),
            "phases"=>records)
    end,
    capabilities=Dict("scientific_garamon_result"=>true,
        "cuda_required_for"=>["gpu_host_owned","gpu_complete","gpu_complete_pinned"],
        "gpu_output"=>"synchronized_and_host_owned",
        "oracle"=>"independent_Int64_ordered_word",
        "gpu_vram_metrics"=>"free_memory_snapshots_not_peak",
        "gpu_kernel_transfer_breakdown"=>"CUDA_CUPTI_trace_text_for_three_phases")))
