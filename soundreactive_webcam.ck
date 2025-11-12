//-----------------------------------------------------------------------------
// name: soundreactive_webcam.ck
// desc: fullscreen webcam + radial tonoscope from mic peaks (no line wavefronts)
// req: ChuGL (GG), mic (adc), webcam
//-----------------------------------------------------------------------------

// ============================== audio =======================================
1024 => int WIN;
2*WIN => int FFTN;
adc => Gain in => Flip accum => blackhole;
in  => PoleZero dc  => FFT fft  => blackhole;
.995 => dc.blockZero;
WIN => accum.size;
Windowing.hann(WIN) => fft.window;
FFTN => fft.size;

44100.0 => float SR;

float samples[0];
complex spec[0];
float mags[0];

3 => int NPEAKS;
float peakHz[NPEAKS];
float peakAmp[NPEAKS];

float smoothHz[NPEAKS];
float smoothAmp[NPEAKS];
0.0 => float smoothIntensity;

200.0 => float MIN_HZ;

// ====================== user-configurable parameters ========================
// amplitude response controls
0.012 => float AMP_THRESHOLD;       // normalized amp must exceed this to react
0.85  => float AMP_RESPONSE_EXP;    // < 1.0 boosts quiet signals, > 1.0 tames them
0.10  => float WAVE_SPEED_SCALE;    // scales wave animation speed
1.00  => float VIDEO_WARP_GAIN;     // scales webcam distortion amount

// color mapping (frequency -> hue range)
120.0  => float COLOR_MIN_HZ;
6200.0 => float COLOR_MAX_HZ;
0.00   => float COLOR_HUE_START;     // 0 = red
1.35   => float COLOR_HUE_END;       // >1.0 wraps for extra rainbow
0.60   => float COLOR_SAT_MIN;
1.00   => float COLOR_SAT_MAX;
0.35   => float COLOR_VAL_MIN;
1.00   => float COLOR_VAL_MAX;
0      => int   COLOR_MODE;          // 0=color, 1=grayscale

// webcam + chroma options
1      => int   USE_WEBCAM;          // set 0 to disable webcam sampling
0      => int   ENABLE_CHROMA_KEY;   // set 1 to enable keying
@(0.0, 1.0, 0.0) => vec3 CHROMA_KEY_COLOR; // default green
0.25  => float CHROMA_SIMILARITY;    // lower = tighter key
0.08  => float CHROMA_SMOOTHNESS;
0.30  => float CHROMA_SPILL_REDUCE;  // 0..1 green channel suppression
0.15  => float CHROMA_DESAT;         // 0..1 grayscale blend near key

// webcam crop + placement (normalized coordinates)
@(1.0, 1.0) => vec2 WEBCAM_SAMPLE_SCALE;   // <1 zooms in
@(0.0, 0.0) => vec2 WEBCAM_SAMPLE_OFFSET;  // shifts sampled region
@(1.0, 1.0) => vec2 WEBCAM_DISPLAY_SCALE;  // <1 shrinks on screen
@(0.0, 0.0) => vec2 WEBCAM_DISPLAY_OFFSET; // moves on screen

180 => int WEBCAM_READY_FRAMES;            // frames to wait for camera to warm up

@(0.05, 0.05, 0.05) => vec3 BACKGROUND_COLOR; // used when webcam disabled/keyed out

fun float clampf( float x, float lo, float hi )
{
    if( x < lo ) return lo;
    if( x > hi ) return hi;
    return x;
}

fun float smooth_tracked( float current, float target, float rise, float fall )
{
    target - current => float diff;
    if( diff > 0.0 ) return current + diff * rise;
    return current + diff * fall;
}

fun void find_peaks()
{
    accum.upchuck(); accum.output( samples );
    fft.upchuck();   fft.spectrum( spec );

    spec.size() => int K;
    K => mags.size;

    for( int k; k < K; k++ ) { (spec[k]$polar).mag => mags[k]; }

    for( int i; i < NPEAKS; i++ ) { 0.0 => peakAmp[i]; 0.0 => peakHz[i]; }

    SR / FFTN => float binHz;

    2 => int k;
    for( ; k < K-2; k++ )
    {
        k * binHz => float hz;
        if( hz < MIN_HZ ) continue;

        (mags[k-1] + mags[k] + mags[k+1]) / 3.0 => float m;

        for( int i; i < NPEAKS; i++ )
        {
            if( m > peakAmp[i] )
            {
                int j;
                for( (NPEAKS-1) => j; j > i; j-- )
                {
                    peakAmp[j-1] => peakAmp[j];
                    peakHz[j-1]  => peakHz[j];
                }
                m  => peakAmp[i];
                hz => peakHz[i];
                break;
            }
        }
    }
}

fun void analysisLoop()
{
    while( true )
    {
        find_peaks();
        (WIN::samp/2) => now;
    }
}
spork ~ analysisLoop();

// ============================== graphics ====================================
GWindow.title( "webcam tonoscope (radial)" );
GWindow.fullscreen();
GG.camera().orthographic();

Webcam cam;
PlaneGeometry quad;
TextureDesc fallbackDesc;
false => fallbackDesc.mips;
1 => fallbackDesc.width;
1 => fallbackDesc.height;
Texture fallbackTex(fallbackDesc);

// WGSL shader: pure radial interference (tonoscope). No line wave fronts.
"
#include FRAME_UNIFORMS
#include DRAW_UNIFORMS
#include STANDARD_VERTEX_INPUT

struct VOut {
    @builtin(position) position : vec4f,
    @location(0) v_uv : vec2f,
};

@group(1) @binding(0) var uWebcam : texture_2d<f32>;
@group(1) @binding(1) var<uniform> uTime       : f32;
@group(1) @binding(2) var<uniform> uCount      : i32;
@group(1) @binding(3) var<uniform> uHz0        : f32;
@group(1) @binding(4) var<uniform> uHz1        : f32;
@group(1) @binding(5) var<uniform> uHz2        : f32;
@group(1) @binding(6) var<uniform> uAmp0       : f32;
@group(1) @binding(7) var<uniform> uAmp1       : f32;
@group(1) @binding(8) var<uniform> uAmp2       : f32;
@group(1) @binding(9) var<uniform> uIntensity  : f32;
@group(1) @binding(10) var<uniform> uScale     : vec2f;
@group(1) @binding(11) var<uniform> uColorHzRange : vec2f;
@group(1) @binding(12) var<uniform> uColorHueRange : vec2f;
@group(1) @binding(13) var<uniform> uColorSatRange : vec2f;
@group(1) @binding(14) var<uniform> uColorValRange : vec2f;
@group(1) @binding(15) var<uniform> uColorMode : i32;
@group(1) @binding(16) var<uniform> uUseWebcam : i32;
@group(1) @binding(17) var<uniform> uChromaSimilaritySmooth : vec2f;
@group(1) @binding(18) var<uniform> uChromaSpillDesat : vec2f;
@group(1) @binding(19) var<uniform> uChromaKeyColor : vec3f;
@group(1) @binding(20) var<uniform> uChromaEnable : i32;
@group(1) @binding(21) var<uniform> uWebcamSampleScale : vec2f;
@group(1) @binding(22) var<uniform> uWebcamSampleOffset : vec2f;
@group(1) @binding(23) var<uniform> uWebcamDisplayScale : vec2f;
@group(1) @binding(24) var<uniform> uWebcamDisplayOffset : vec2f;
@group(1) @binding(25) var<uniform> uBackgroundColor : vec3f;
@group(1) @binding(26) var<uniform> uWarpGain : f32;

fn hsv2rgb(h : f32, s : f32, v : f32) -> vec3f {
    let k = vec3f(0.0, 2.0/3.0, 1.0/3.0);
    let p = abs(fract(vec3f(h) + k)*6.0 - 3.0);
    return v * mix(vec3f(1.0), clamp(p-1.0, vec3f(0.0), vec3f(1.0)), s);
}

fn toGrayscale(rgb : vec3f) -> vec3f {
    let luma = dot(rgb, vec3f(0.299, 0.587, 0.114));
    return vec3f(luma);
}

fn sampleWebcam(uv : vec2f) -> vec4f {
    if (uUseWebcam == 0) {
        return vec4f(uBackgroundColor, 0.0);
    }
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
        return vec4f(uBackgroundColor, 0.0);
    }
    let dims = textureDimensions(uWebcam);
    let size = vec2f(f32(dims.x), f32(dims.y));
    let samplePos = clamp(floor(uv * size), vec2f(0.0, 0.0), size - vec2f(1.0, 1.0));
    let coord = vec2i(i32(samplePos.x), i32(samplePos.y));
    var rgb = textureLoad(uWebcam, coord, 0).rgb;
    var alpha = 1.0;
    if (uChromaEnable == 1) {
        let key = uChromaKeyColor;
        let similarity = uChromaSimilaritySmooth.x;
        let smoothness = max(uChromaSimilaritySmooth.y, 1e-5);
        let spill = clamp(uChromaSpillDesat.x, 0.0, 1.0);
        let desat = clamp(uChromaSpillDesat.y, 0.0, 1.0);
        let diff = distance(rgb, key);
        alpha = smoothstep(similarity, similarity + smoothness, diff);
        let suppressedG = mix(rgb.g * (1.0 - spill), rgb.g, alpha);
        rgb = vec3f(rgb.r, suppressedG, rgb.b);
        let gray = toGrayscale(rgb);
        rgb = mix(rgb, gray, (1.0 - alpha) * desat);
    }
    return vec4f(rgb, alpha);
}

fn rippleContribution(xy : vec2f, time : f32, hz : f32, amp : f32) -> vec2f {
    let safeAmp = max(amp, 0.0);
    if (safeAmp <= 1e-6) {
        return vec2f(0.0, 0.0);
    }
    let safeHz = max(hz, 1.0);
    let r = length(xy);
    let k = 0.060 * sqrt(safeHz);
    let ph = 1.0*time + 0.0020*safeHz*time;
    let s = sin(r * k * 6.2831853 + ph);
    let ring = pow(abs(s), 5.0);
    return vec2f(safeAmp * ring, safeAmp);
}

fn fieldValue(xy : vec2f,
              time : f32,
              count : i32,
              Hz : array<f32,3>,
              Amp : array<f32,3>) -> f32 {
    let base = sin(dot(vec2f(0.86, 0.52), xy) * 3.8 + time*0.9) +
               sin(dot(vec2f(-0.32, 1.15), xy) * 4.1 - time*0.7) +
               sin(dot(vec2f(1.22, -0.64), xy) * 4.6 + time*0.55);
    var accum : f32 = 0.45 * base;
    var weight : f32 = 0.45;

    if (count >= 1) {
        let c0 = rippleContribution(xy, time, Hz[0], Amp[0]);
        accum += c0.x;
        weight += c0.y;
    }
    if (count >= 2) {
        let c1 = rippleContribution(xy, time, Hz[1], Amp[1]);
        accum += c1.x;
        weight += c1.y;
    }
    if (count >= 3) {
        let c2 = rippleContribution(xy, time, Hz[2], Amp[2]);
        accum += c2.x;
        weight += c2.y;
    }

    return accum / weight;
}

@vertex
fn vs_main(in : VertexInput) -> VOut {
    var o : VOut;
    let u_draw : DrawUniforms = u_draw_instances[in.instance];
    o.v_uv = in.uv;
    let world = u_draw.model * vec4f(in.position, 1.0);
    o.position = (u_frame.projection * u_frame.view) * world;
    return o;
}

@fragment
fn fs_main(in : VOut) -> @location(0) vec4f {
    let count = clamp(uCount, 1, 3);
    var Hz  = array<f32,3>(uHz0,uHz1,uHz2);
    var Amp = array<f32,3>(uAmp0,uAmp1,uAmp2);

    // center and scale
    let c = in.v_uv - vec2f(0.5, 0.5);
    let xy = vec2f(c.x, c.y) * uScale;

    // denser rings + harder edges
    let field = fieldValue(xy, uTime, count, Hz, Amp);
    let delta = 0.002;
    let fieldX = fieldValue(xy + vec2f(delta, 0.0), uTime, count, Hz, Amp);
    let fieldY = fieldValue(xy + vec2f(0.0, delta), uTime, count, Hz, Amp);
    let grad = vec2f(fieldX - field, fieldY - field) / delta;
    let acc = field;
    let accClamped = clamp(acc, 0.0, 1.0);

    // intensity and color mapping
    let dom = Hz[0];
    let minHz = max(uColorHzRange.x, 1.0);
    let maxHz = max(uColorHzRange.y, minHz + 1e-3);
    let safeDom = clamp(dom, minHz, maxHz);
    let logMin = log(minHz);
    let logMax = log(maxHz);
    let logSpan = max(logMax - logMin, 1e-6);
    let hzNorm = clamp((log(safeDom) - logMin) / logSpan, 0.0, 1.0);
    let hueRaw = mix(uColorHueRange.x, uColorHueRange.y, hzNorm);
    let hue = fract(hueRaw);
    let sat = mix(uColorSatRange.x, uColorSatRange.y, accClamped);
    let valBase = mix(uColorValRange.x, uColorValRange.y, accClamped);
    let val = clamp(uIntensity * valBase, 0.0, 1.0);
    var tint = hsv2rgb(hue, sat, val);

    let baseUV = in.v_uv * uWebcamDisplayScale + uWebcamDisplayOffset;
    let sampleUV = baseUV * uWebcamSampleScale + uWebcamSampleOffset;
    let warpStrength = uWarpGain * (0.04 + 0.20 * accClamped);
    let warpedUV = sampleUV + grad * warpStrength;
    let webcamSample = sampleWebcam(warpedUV);
    var camRGB = mix(uBackgroundColor, webcamSample.rgb, webcamSample.a);

    // much stronger overlay so rings are visible
    let mixAmt = clamp(0.90*acc + 0.30, 0.0, 1.0); // 0.30..1.20, clamp to stay in gamut
    var outRGB = mix(camRGB, tint, mixAmt);

    if (uColorMode == 1) {
        outRGB = toGrayscale(outRGB);
    }

    return vec4f(outRGB, 1.0);
}
" @=> string wgsl;

ShaderDesc sd;
wgsl => sd.vertexCode;
wgsl => sd.fragmentCode;
Shader sh(sd);
Material mat;
sh => mat.shader;

fun void apply_visual_config()
{
    @(COLOR_MIN_HZ, COLOR_MAX_HZ) => vec2 colorHzRange;
    @(COLOR_HUE_START, COLOR_HUE_END) => vec2 colorHueRange;
    @(COLOR_SAT_MIN, COLOR_SAT_MAX) => vec2 colorSatRange;
    @(COLOR_VAL_MIN, COLOR_VAL_MAX) => vec2 colorValRange;
    @(CHROMA_SIMILARITY, CHROMA_SMOOTHNESS) => vec2 chromaSimSmooth;
    @(CHROMA_SPILL_REDUCE, CHROMA_DESAT) => vec2 chromaSpillDesat;

    mat.uniformFloat2(11, colorHzRange);
    mat.uniformFloat2(12, colorHueRange);
    mat.uniformFloat2(13, colorSatRange);
    mat.uniformFloat2(14, colorValRange);
    mat.uniformInt(15, COLOR_MODE);
    mat.uniformInt(16, USE_WEBCAM);
    mat.uniformFloat2(17, chromaSimSmooth);
    mat.uniformFloat2(18, chromaSpillDesat);
    mat.uniformFloat3(19, CHROMA_KEY_COLOR);
    mat.uniformInt(20, ENABLE_CHROMA_KEY);
    mat.uniformFloat2(21, WEBCAM_SAMPLE_SCALE);
    mat.uniformFloat2(22, WEBCAM_SAMPLE_OFFSET);
    mat.uniformFloat2(23, WEBCAM_DISPLAY_SCALE);
    mat.uniformFloat2(24, WEBCAM_DISPLAY_OFFSET);
    mat.uniformFloat3(25, BACKGROUND_COLOR);
    mat.uniformFloat(26, VIDEO_WARP_GAIN);
}

fun void bind_webcam_texture()
{
    if( USE_WEBCAM )
    {
        mat.texture(0, cam.texture());
    }
    else
    {
        mat.texture(0, fallbackTex);
    }
}

fun void ensure_webcam_ready()
{
    if( USE_WEBCAM == 0 ) return;
    if( cam.width() > 0 && cam.height() > 0 ) return;

    <<< "[webcam] waiting for frames... grant camera access if prompted." >>>;

    for( int attempt; attempt < WEBCAM_READY_FRAMES; attempt++ )
    {
        GG.nextFrame() => now;
        if( cam.width() > 0 && cam.height() > 0 ) return;
    }

    <<< "[webcam] no frames detected; disabling webcam feed. Re-enable once camera is ready." >>>;
    0 => USE_WEBCAM;
    apply_visual_config();
    bind_webcam_texture();
}

// defaults
mat.uniformFloat(1, 0.0);   // uTime
mat.uniformInt(2, 0);       // uCount
mat.uniformFloat(3, 0.0);   // uHz0
mat.uniformFloat(4, 0.0);   // uHz1
mat.uniformFloat(5, 0.0);   // uHz2
mat.uniformFloat(6, 0.0);   // uAmp0
mat.uniformFloat(7, 0.0);   // uAmp1
mat.uniformFloat(8, 0.0);   // uAmp2
mat.uniformFloat(9, 1.0);   // uIntensity
@(4.0, 4.0) => vec2 scale;  // larger radial domain
mat.uniformFloat2(10, scale);
apply_visual_config();
bind_webcam_texture();
ensure_webcam_ready();

// construct mesh with geometry + material and scale to fill screen
GMesh screen(quad, mat) --> GG.scene();
screen.sca(@(20.0, 20.0, 1.0));  // cover the view

// push peaks to uniforms (with fallback if silent)
fun void update_uniforms()
{
    0.0 => float maxA;
    for( int i; i < NPEAKS; i++ ) if( peakAmp[i] > maxA ) peakAmp[i] => maxA;

    0 => int count;
    for( int i; i < NPEAKS; i++ )
        if( peakHz[i] > 0.0 && peakAmp[i] > 0.0 ) count++;

    if( count < 1 )
    {
        220.0 => peakHz[0];
        0.2   => peakAmp[0];
        1     => count;
        1.0   => maxA;
    }
    if( maxA <= 1e-9 ) 1.0 => maxA;
    if( count > 3 ) 3 => count;

    0 => int displayCount;
    0.0 => float ampSum;
    Math.max(0.005, AMP_THRESHOLD * 0.6) => float displayGate;

    for( int i; i < NPEAKS; i++ )
    {
        false => int active;
        if( i < count && peakHz[i] > 0.0 && peakAmp[i] > 0.0 ) true => active;

        float targetHz;
        float targetAmp;
        if( active )
        {
            peakHz[i] => targetHz;
            (peakAmp[i]/maxA) => targetAmp;
        }
        else
        {
            0.0 => targetHz;
            0.0 => targetAmp;
        }

        if( targetAmp < AMP_THRESHOLD )
        {
            0.0 => targetAmp;
        }
        else
        {
            Math.pow(targetAmp, AMP_RESPONSE_EXP) => targetAmp;
        }

        if( smoothAmp[i] <= 1e-6 && targetAmp > 0.0 )
        {
            targetAmp => smoothAmp[i];
            targetHz  => smoothHz[i];
        }
        else
        {
            smooth_tracked( smoothHz[i], targetHz, 0.30, 0.08 ) => smoothHz[i];
            smooth_tracked( smoothAmp[i], targetAmp, 0.55, 0.10 ) => smoothAmp[i];
        }

        if( smoothAmp[i] > 0.0 ) ampSum + smoothAmp[i] => ampSum;
        if( smoothAmp[i] > displayGate ) displayCount++;
    }

    if( displayCount < 1 ) 1 => displayCount;

    mat.uniformInt(2, displayCount);
    mat.uniformFloat(3, smoothHz[0]);
    mat.uniformFloat(4, smoothHz[1]);
    mat.uniformFloat(5, smoothHz[2]);
    mat.uniformFloat(6, smoothAmp[0]);
    mat.uniformFloat(7, smoothAmp[1]);
    mat.uniformFloat(8, smoothAmp[2]);

    displayCount => int denom;
    if( denom < 1 ) 1 => denom;

    (ampSum / denom) => float inten;
    clampf(inten, 0.35, 1.0) => inten;

    if( smoothIntensity <= 0.0 ) inten => smoothIntensity;
    else smooth_tracked( smoothIntensity, inten, 0.25, 0.06 ) => smoothIntensity;

    mat.uniformFloat(9, smoothIntensity);
}

// ============================== loop ========================================
now => time start;
while( true )
{
    ((now - start)/second)$float => float t;
    mat.uniformFloat(1, t * WAVE_SPEED_SCALE);   // uTime (scaled)
    update_uniforms();
    GG.nextFrame() => now;
}

