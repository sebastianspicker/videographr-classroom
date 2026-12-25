import ExperimentalResearch

/// Metal source of the perspective view. Thresholds come from the package, so the shader and its
/// CPU reference in `scripts/gaussian_checks` cannot drift apart.
///
/// Splats are drawn far to near into two linear layers: light, and depth with uncertainty. The
/// final pass asks for every pixel whether the recording camera could see that point, and draws
/// hatching where it could not.
enum GaussianShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct SurfaceSplat { float4 positionOpacity; float4 tangentU; float4 tangentV; float4 texture; };
    struct CloudSplat { float4 positionOpacity; packed_float3 diagonalFirst; packed_float3 diagonalSecond; ushort4 color; };
    struct GaussianView {
        float4 right; float4 up; float4 forward; float4 position;
        float2 scale; float2 viewport;
        float nearClip; float maximumSigma; float minimumVariance; float marksUncertainty; float hatchPeriod;
    };
    struct Raster {
        float4 position [[position]];
        float2 local; float2 uv; float3 light; float opacity; float depth; float uncertainty;
    };
    struct Layers { float4 light [[color(0)]]; float4 depth [[color(1)]]; };

    static inline float ramp(float value, float low, float high) {
        float t = clamp((value - low) / (high - low), 0.0f, 1.0f);
        return t * t * (3.0f - 2.0f * t);
    }
    // Mirrors GaussianEvidence.uncertainty.
    static inline float uncertaintyOf(float stretch, bool edge) {
        if (!isfinite(stretch)) { return 1.0f; }
        return max(ramp(stretch, \(GaussianEvidence.stretchOnset), \(GaussianEvidence.stretchFull)), edge ? \(GaussianEvidence.occlusionEdgeUncertainty) : 0.0f);
    }
    static inline float2 cornerOf(uint vertexID) {
        return float2(vertexID % 2 == 0 ? -3.0f : 3.0f, vertexID < 2 ? -3.0f : 3.0f);
    }
    static inline Raster emptyRaster() {
        // Every corner shares one clipped position, so the quad has no area.
        Raster out;
        out.position = float4(0.0f, 0.0f, -1.0f, 1.0f);
        out.local = float2(0.0f); out.uv = float2(0.0f); out.light = float3(0.0f);
        out.opacity = 0.0f; out.depth = 0.0f; out.uncertainty = 0.0f;
        return out;
    }

    // Mirrors GaussianProjection.project: a disc in the estimated depth surface.
    vertex Raster surfaceVertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                                const device SurfaceSplat* splats [[buffer(0)]],
                                const device uint* order [[buffer(1)]],
                                constant GaussianView& view [[buffer(2)]]) {
        SurfaceSplat splat = splats[order[instanceID]];
        float3 delta = splat.positionOpacity.xyz - view.position.xyz;
        float depth = dot(delta, view.forward.xyz);
        if (!(depth > view.nearClip)) { return emptyRaster(); }
        float2 lateral = float2(dot(delta, view.right.xyz), dot(delta, view.up.xyz)) / depth;
        float3 tangentU = splat.tangentU.xyz, tangentV = splat.tangentV.xyz;
        float2 axisU = (float2(dot(tangentU, view.right.xyz), dot(tangentU, view.up.xyz))
                        - lateral * dot(tangentU, view.forward.xyz)) * view.scale / depth;
        float2 axisV = (float2(dot(tangentV, view.right.xyz), dot(tangentV, view.up.xyz))
                        - lateral * dot(tangentV, view.forward.xyz)) * view.scale / depth;
        float extent = max(length(float2(axisU.y, axisV.y)), length(float2(axisU.x, axisV.x)) * view.scale.y / view.scale.x);
        // From the axes before the size clamp.
        float stretch = abs(axisU.x * axisV.y - axisU.y * axisV.x) / max(splat.tangentV.w, 1e-12f);
        float limit = extent > view.maximumSigma ? view.maximumSigma / extent : 1.0f;
        Raster out;
        out.local = cornerOf(vertexID);
        out.position = float4(lateral * view.scale + (out.local.x * axisU + out.local.y * axisV) * limit, 0.0f, 1.0f);
        out.uv = splat.texture.xy + out.local * splat.texture.zw;
        out.light = float3(0.0f);
        out.opacity = splat.positionOpacity.w;
        out.depth = depth;
        out.uncertainty = uncertaintyOf(stretch, splat.tangentU.w > 0.5f);
        return out;
    }

    // Covariance (xx, xy, xz, yy, yz, zz) times a vector.
    static inline float3 spread(float3 first, float3 second, float3 axis) {
        return float3(dot(first, axis), dot(float3(first.y, second.x, second.y), axis), dot(float3(first.z, second.y, second.z), axis));
    }
    // Upper triangle of the footprint covariance in pixels: uu, uv, vv.
    static inline float3 footprintOf(float3 first, float3 second, float3 u, float3 v, float minimumVariance) {
        float3 spreadV = spread(first, second, v);
        return float3(dot(u, spread(first, second, u)) + minimumVariance, dot(u, spreadV), dot(v, spreadV) + minimumVariance);
    }

    vertex Raster cloudVertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                              const device CloudSplat* splats [[buffer(0)]],
                              const device uint* order [[buffer(1)]],
                              constant GaussianView& view [[buffer(2)]]) {
        CloudSplat splat = splats[order[instanceID]];
        float3 position = splat.positionOpacity.xyz, delta = position - view.position.xyz;
        float depth = dot(delta, view.forward.xyz);
        if (!(depth > view.nearClip)) { return emptyRaster(); }
        float2 lateral = float2(dot(delta, view.right.xyz), dot(delta, view.up.xyz)) / depth;
        float2 half_ = view.viewport * 0.5f, pixels = view.scale * half_;
        float3 first = float3(splat.diagonalFirst), second = float3(splat.diagonalSecond);
        // Rows of the projection's Jacobian in world axes.
        float3 u = pixels.x / depth * (view.right.xyz - lateral.x * view.forward.xyz);
        float3 v = pixels.y / depth * (view.up.xyz - lateral.y * view.forward.xyz);
        float3 footprint = footprintOf(first, second, u, v, view.minimumVariance);
        // Cholesky factor: any square root of the covariance spans the same Gaussian.
        float a = sqrt(footprint.x), b = footprint.y / a, c = sqrt(max(1e-6f, footprint.z - b * b));
        Raster out;
        out.local = cornerOf(vertexID);
        out.position = float4(lateral * view.scale + float2(out.local.x * a, out.local.x * b + out.local.y * c) / half_, 0.0f, 1.0f);
        out.uv = float2(0.0f);
        out.light = float3(float(splat.color.x), float(splat.color.y), float(splat.color.z)) / 65535.0f;
        out.opacity = splat.positionOpacity.w;
        out.depth = depth;
        out.uncertainty = 0.0f;
        if (view.marksUncertainty > 0.0f) {
            // The recording camera sits at the origin and looks along z.
            float3 sourceU = pixels.x / position.z * float3(1.0f, 0.0f, -position.x / position.z);
            float3 sourceV = pixels.y / position.z * float3(0.0f, 1.0f, -position.y / position.z);
            float3 recorded = footprintOf(first, second, sourceU, sourceV, view.minimumVariance);
            float shown = footprint.x * footprint.z - footprint.y * footprint.y;
            float stretch = sqrt(shown / max(recorded.x * recorded.z - recorded.y * recorded.y, 1e-12f));
            out.uncertainty = uncertaintyOf(stretch, splat.color.w > 0);
        }
        return out;
    }

    static inline Layers layersOf(float3 light, Raster in) {
        float alpha = in.opacity * exp(-0.5f * dot(in.local, in.local));
        Layers out;
        out.light = float4(light * alpha, alpha);
        out.depth = float4(in.depth * alpha, in.uncertainty * alpha, 0.0f, alpha);
        return out;
    }
    fragment Layers surfaceFragment(Raster in [[stage_in]], texture2d<float> source [[texture(0)]]) {
        constexpr sampler bilinear(filter::linear, address::clamp_to_edge);
        return layersOf(source.sample(bilinear, in.uv).rgb, in);
    }
    fragment Layers cloudFragment(Raster in [[stage_in]]) { return layersOf(in.light, in); }

    // Full-screen triangle.
    vertex float4 finalVertex(uint vertexID [[vertex_id]]) {
        return float4(vertexID == 1 ? 3.0f : -1.0f, vertexID == 2 ? 3.0f : -1.0f, 0.0f, 1.0f);
    }
    static inline float encode(float light) {
        float value = clamp(light, 0.0f, 1.0f);
        return value <= 0.0031308f ? value * 12.92f : 1.055f * pow(value, 1.0f / 2.4f) - 0.055f;
    }
    // Shadow-map test of a displayed point against the first surface the recording camera saw.
    static inline float recordedShare(float3 point, float2 scale, texture2d<float> front) {
        if (!(point.z > 0.0f)) { return 0.0f; }
        float2 uv = float2(point.x * scale.x / point.z + 1.0f, 1.0f - point.y * scale.y / point.z) * 0.5f;
        if (!(uv.x >= 0.0f && uv.x < 1.0f && uv.y >= 0.0f && uv.y < 1.0f)) { return 0.0f; }
        float4 surface = front.read(uint2(uint(uv.x * float(front.get_width())), uint(uv.y * float(front.get_height()))));
        if (!(surface.w > 0.5f)) { return 0.0f; }
        return 1.0f - ramp(point.z * surface.w / surface.x - 1.0f,
                           \(GaussianEvidence.recordedTolerance.lowerBound), \(GaussianEvidence.recordedTolerance.upperBound));
    }
    fragment float4 finalFragment(float4 position [[position]], constant GaussianView& view [[buffer(0)]],
                                  texture2d<float> light [[texture(0)]], texture2d<float> depths [[texture(1)]],
                                  texture2d<float> front [[texture(2)]]) {
        bool stripe = fmod(position.x + position.y, view.hatchPeriod) < view.hatchPeriod * 0.35f;
        float3 hatch = stripe ? float3(0.36f, 0.38f, 0.42f) : float3(0.055f, 0.065f, 0.08f);
        uint2 pixel = uint2(uint(position.x), uint(position.y));
        float4 layer = depths.read(pixel);
        if (!(layer.w > 0.01f)) { return float4(hatch, 1.0f); }
        float2 plane = float2(position.x / view.viewport.x * 2.0f - 1.0f, 1.0f - position.y / view.viewport.y * 2.0f) / view.scale;
        float3 point = view.position.xyz + layer.x / layer.w
            * (view.forward.xyz + plane.x * view.right.xyz + plane.y * view.up.xyz);
        float visible = ramp(layer.w * recordedShare(point, view.scale, front),
                             \(GaussianEvidence.hatchFade.lowerBound), \(GaussianEvidence.hatchFade.upperBound));
        float4 sum = light.read(pixel);
        float3 color = float3(encode(sum.x / sum.w), encode(sum.y / sum.w), encode(sum.z / sum.w));
        // Amber marks stretched areas and depth edges; zero leaves the colour as is.
        color = mix(color, float3(1.0f, 0.62f, 0.0f), layer.y / layer.w * view.marksUncertainty * 0.65f);
        return float4(mix(hatch, color, visible), 1.0f);
    }
    """
}
