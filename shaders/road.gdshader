shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
uniform sampler2D color_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rough_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float wetness=0.6;
void fragment() {
 vec2 tc=vec2(UV.x*2.0,UV.y);
 vec3 c=texture(color_tex,tc).rgb;
 float aa=max(fwidth(UV.x),0.0001);
 float center=1.0-smoothstep(0.0035,0.0035+aa,abs(abs(UV.x-0.5)-0.011));
 float edge=1.0-smoothstep(0.007,0.007+aa,min(UV.x,1.0-UV.x)-0.012);
 ALBEDO=mix(mix(c,vec3(0.82,0.57,0.10),center),vec3(0.79,0.82,0.79),edge);
 NORMAL_MAP=texture(normal_tex,tc).rgb;
 NORMAL_MAP_DEPTH=mix(1.0,0.72,wetness);
 ROUGHNESS=mix(texture(rough_tex,tc).r,0.19,wetness);
 METALLIC=0.10*wetness;
 CLEARCOAT=wetness*0.72;
 CLEARCOAT_ROUGHNESS=mix(0.5,0.12,wetness);
}
