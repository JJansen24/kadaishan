#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTravel;
uniform float uNight;
uniform sampler2D uWeather;
out vec4 fragColor;

vec2 weather(vec2 at) {
    return texture(uWeather, (fract(at)*768.0 + 0.5)/769.0).rg;
}

void main() {
    vec2 uv = FlutterFragCoord().xy / uSize;
    float t = uTravel;
    // Camera moves up through two different altitudes. The nearest bank
    // expands fastest. Follow the same flight path backwards on return.
    vec2 focus = vec2(0.52, 0.46) + (t-0.5)*vec2(0.07, -0.10);
    vec2 p = (uv-focus)*uSize/max(uSize.x,uSize.y);
    vec2 farUV = p*(0.86-0.43*t) + vec2(0.34+0.09*t,0.65+0.16*t);
    vec2 haze = weather(farUV);
    vec2 nearUV = p*(1.17-1.03*t) + vec2(0.86-0.09*t,0.28+0.165*t);
    vec2 bank = weather(nearUV + (haze-0.5)*0.043);
    vec2 wisps = weather(nearUV*2.9 + bank*0.053);
    float radius = length((uv-focus)*vec2(1.0,1.18));
    float depth = 1.0 - abs(t*2.0-1.0);
    float density = dot(vec3(bank.r,haze.r,wisps.r), vec3(0.56,0.33,0.11));
    float edge = depth*1.60 + radius*1.27 + density*0.97 - 1.82;
    float cover = smoothstep(-0.39,0.25,edge);
    float fog = smoothstep(0.23,0.91,depth);
    float alpha = mix(cover,1.0,fog) * smoothstep(0.0,0.21,depth);
    float sun = 0.68*bank.g + 0.32*haze.g;
    float luma = smoothstep(0.04,1.02, sun*0.72 + 0.48*density
        + 0.14*(0.65-uv.y) - 0.12*radius + 0.06*(wisps.g-0.5));
    vec3 shade = mix(vec3(0.56,0.65,0.75),vec3(0.075,0.088,0.122),uNight);
    vec3 light = mix(vec3(1.0,0.995,0.975),vec3(0.49,0.535,0.60),uNight);
    fragColor = vec4(mix(shade,light,luma)*alpha,alpha);
}
