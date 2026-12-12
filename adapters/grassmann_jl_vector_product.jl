const GB_GRASSMANN_MODULE = Ref{Union{Nothing,Module}}(nothing)

function gb_grassmann_module()
    cached=GB_GRASSMANN_MODULE[]
    isnothing(cached) || return cached
    root=GaramonBench.ensure_external_ga_source("grassmann_jl")
    grassmann=mktempdir() do project
        # Grassmann's StaticArrays extension must see the same versions
        # as the packages already loaded from the benchmark environment.
        dependencies=Dict("Grassmann"=>"4df31cd9-4c27-5bea-88d0-e6a7146666d8")
        compat=Dict{String,String}()
        shared=("StaticArrays","StaticArraysCore","PrecompileTools","Preferences")
        for (uuid,dependency) in GaramonBench.Pkg.dependencies()
            dependency.name in shared && !isnothing(dependency.version) || continue
            dependencies[dependency.name]=string(uuid)
            compat[dependency.name]="="*string(dependency.version)
        end
        GaramonBench.write_toml(joinpath(project,"Project.toml"),Dict("deps"=>dependencies,
            "compat"=>compat,"sources"=>Dict("Grassmann"=>Dict("path"=>root))))
        julia=joinpath(Sys.BINDIR,Base.julia_exename())
        setup="using Pkg; Pkg.instantiate(update_registry=false,allow_autoprecomp=false)"
        run(`$julia --startup-file=no --threads=1,0 --project=$project -e $setup`)
        pushfirst!(LOAD_PATH,project)
        try
            Base.require(Main,:Grassmann)
        finally
            popfirst!(LOAD_PATH)
        end
    end
    realpath(dirname(dirname(pathof(grassmann))))==realpath(root) ||
        error("Grassmann was not loaded from the pinned Julia artifact")
    GB_GRASSMANN_MODULE[]=grassmann
end

function gb_grassmann_build(fixture,case,directory)
    case["precision"]=="Float32" || error("Grassmann comparison requires Float32")
    grassmann=gb_grassmann_module()
    source_revision=GaramonBench._external_ga_spec("grassmann_jl").revision
    (;fixture,route="grassmann_jl",scalar_type=Float32,bits=0,source_revision,grassmann,
        library_path=nothing)
end

function gb_grassmann_prepare(built,case,directory)
    fixture=built.fixture
    julia_state=gb_prepare_vectors(fixture,case,directory;scalar_type=Float32)
    inputs=Base.invokelatest() do
        space=built.grassmann.Submanifold(3)
        vector_type=built.grassmann.Chain{space,1}
        [map(c->vector_type(Float32(c[1]),Float32(c[2]),Float32(c[3])),pair)
            for pair in fixture.coefficients]
    end
    (;built...,julia_state,library=nothing,inputs)
end

function gb_grassmann_products(coefficients,inputs)
    output=Matrix{Float32}(undef,4,length(inputs))
    for (column,(left,right)) in enumerate(inputs)
        # An EGA3 grade-one product is a quaternion. Grassmann stores its
        # scalar and ordered bivectors at masks 0, 3, 5 and 6.
        values=coefficients(left*right)
        eltype(values)===Float32 || error("Grassmann product changed coefficient precision")
        for i in 1:4
            output[i,column]=values[i]
        end
    end
    output
end

# Enter the package's world once per batch when it was loaded in build().
gb_grassmann_execute(state)=Base.invokelatest() do
    gb_grassmann_products(state.grassmann.value,state.inputs)
end
