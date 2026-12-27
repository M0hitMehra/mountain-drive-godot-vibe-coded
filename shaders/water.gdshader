shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled;
uniform float wetness=1.0;
float hash(vec2 p){return fract(sin(dot(p,vec2(12.9898,78.233)))*43758.5453);}
void fragment(){
 vec2 p=UV*5.0;
 vec2 cell=floor(p);
 vec2 q=fract(p)-0.5;
 float h=hash(cell);
 float phase=fract(TIME*0.63+h*7.0);
 float dist=length(q);
 float ring=sin((dist-phase*0.64)*65.0)*exp(-abs(dist-phase*0.64)*23.0)*(1.0-phase);
 float rim=1.0-smoothstep(0.33,0.49,length(UV-0.5));
 ALBEDO=vec3(0.055,0.085,0.10);
 METALLIC=0.68;
 ROUGHNESS=0.09;
 NORMAL_MAP=vec3(0.5+q.x*ring*0.28,0.5+q.y*ring*0.28,1.0);
 ALPHA=0.78*wetness*rim;
}
