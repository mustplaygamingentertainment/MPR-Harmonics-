/**
 * =============================================================================
 * MPR Harmonic Exposure & Tone - V1.2 (Original Limits + Fixed Wave)
 * =============================================================================
 * Copyright (c) 2026 Wrench & Must Play Reviews. All rights reserved.
 * Uses continuous luma-driven harmonic frequencies to perform edge-aware
 * Local Tone Mapping, Shadow Lifting, and Highlight Compression.
 * Fixed: Hardcoded wave radius to 1.0 to prevent halos, restored original slider limits.
 * * * LICENSE: MIT License
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 * * The above copyright notice and this permission notice shall be included in all
 * copies or substantial portions of the Software.
 * * DISCLAIMER OF LIABILITY:
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 * * OPEN SOURCE ATTRIBUTIONS:
 * - Interleaved Gradient Noise (IGN) by Jorge Jimenez (Activision Blizzard)
 * - Standard library dependencies via ReShade.fxh (crosire)
 * =============================================================================
 */

#include "ReShade.fxh"

// ------------------------------------------------------------------------------------------------
// 1. UI SETTINGS
// ------------------------------------------------------------------------------------------------

uniform float fExposure < ui_category = "1. Global Exposure"; ui_type = "slider"; ui_label = "Base Exposure Offset"; ui_min = -2.0; ui_max = 2.0; > = 0.0;

uniform float fShadowLift < ui_category = "2. Harmonic Tone Repair"; ui_type = "slider"; ui_label = "Harmonic Shadow Lift (Dodge)"; ui_min = 0.0; ui_max = 2.0; > = 0.8;
uniform float fHighlightCompress < ui_category = "2. Harmonic Tone Repair"; ui_type = "slider"; ui_label = "Harmonic Highlight Compress (Burn)"; ui_min = 0.0; ui_max = 2.0; > = 1.0;
uniform float fMidtoneContrast < ui_category = "2. Harmonic Tone Repair"; ui_type = "slider"; ui_label = "Local Micro-Contrast"; ui_min = 0.0; ui_max = 1.0; > = 0.2;

// ------------------------------------------------------------------------------------------------
// 2. HELPER FUNCTIONS
// ------------------------------------------------------------------------------------------------

float getLuminance(float3 rgb) { return dot(rgb, float3(0.2126, 0.7152, 0.0722)); }

float GetIGN(float2 uv) {
    float3 magic = float3(0.06711056, 0.00583715, 52.9829189);
    return frac(magic.z * frac(dot(uv * float2(BUFFER_WIDTH, BUFFER_HEIGHT), magic.xy)));
}

// ------------------------------------------------------------------------------------------------
// 3. MAIN SHADER
// ------------------------------------------------------------------------------------------------

float4 PSHarmonicExposure(float4 pos : SV_Position, float2 uv : TexCoord) : SV_Target {
    float3 centerColor = tex2D(ReShade::BackBuffer, uv).rgb;
    
    // Apply Base Global Exposure
    centerColor *= exp2(fExposure);
    float centerLuma = getLuminance(centerColor);
    
    // 1. Generate the Harmonic Wave Ping
    float spatialJitter = GetIGN(uv) * 6.28318;
    // Hardcoded Wave Pitch to 10.0
    float base_wave = (centerLuma * 10.0 * 6.28318) + spatialJitter;
    float2 px = float2(1.0 / BUFFER_WIDTH, 1.0 / BUFFER_HEIGHT);
    
    float localLumaSum = 0.0;
    int samples = 6; // Very cheap 6-point circular wave scan
    
    for (int i = 0; i < samples; i++) {
        float theta = float(i) * (6.28318 / float(samples));
        float w_x = cos(base_wave + theta);
        float w_y = sin(base_wave + theta);
        
        // Hardcoded Wave Spread (Radius) to 1.0 to prevent halos
        float2 offset = float2(w_x, w_y) * 1.0 * px;
        float3 tapColor = tex2D(ReShade::BackBuffer, saturate(uv + offset)).rgb;
        localLumaSum += getLuminance(tapColor);
    }
    
    // 2. Calculate the Local Average (The Neighborhood)
    float localAvgLuma = localLumaSum / float(samples);
    
    // 3. The Harmonic Tone Repair Logic
    float3 finalColor = centerColor;
    
    // SHADOW LIFT (Center is dark, but neighborhood is brighter)
    float shadowMask = smoothstep(0.4, 0.0, centerLuma) * smoothstep(0.0, 0.5, localAvgLuma);
    finalColor += finalColor * shadowMask * fShadowLift;
    
    // HIGHLIGHT COMPRESS (Center is very bright, but neighborhood is darker)
    float highlightMask = smoothstep(0.6, 1.0, centerLuma) * smoothstep(1.0, 0.5, localAvgLuma);
    // Soft shoulder curve to save color data from blowing out
    float3 compressedColor = finalColor / (1.0 + finalColor * fHighlightCompress);
    finalColor = lerp(finalColor, compressedColor, highlightMask);
    
    // MIDTONE CONTRAST (Pulls detail out of flat textures)
    float detailDelta = centerLuma - localAvgLuma;
    finalColor += finalColor * detailDelta * fMidtoneContrast;

    return float4(finalColor, 1.0);
}

technique MPR_Harmonic_Exposure {
    pass MainRender {
        VertexShader = PostProcessVS;
        PixelShader = PSHarmonicExposure;
    }
}