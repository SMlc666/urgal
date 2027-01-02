class_name UrgalRdAffineExecutor
extends RefCounted

## Executes an already validated engine-neutral quad list in the caller's
## active main-device batch. Owns only its shader and pipeline cache, never
## the device, texture bindings, resident target, or submission boundary.
const _Cache := preload("res://addons/urgal_core/render/urgal_rd_texture_cache.gd")
const _Batch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")
const _Targets := preload("res://addons/urgal_core/render/urgal_rd_resident_targets.gd")
const _Transient := preload("res://addons/urgal_core/render/urgal_rd_transient_image_targets.gd")

const _PARAMS := """
layout(push_constant, std430) uniform DrawParams {
	vec4 canvas;
	vec4 p01;
	vec4 p23;
	vec4 uv;
	vec4 flags;
} draw_params;
"""
const _VERTEX := """#version 450
""" + _PARAMS + """
layout(location=0) out vec2 texcoord;
layout(location=1) out float opacity;
layout(location=2) out float ignore_source_alpha;
void main() {
	// Native TL, BL, BR, TR and the same two triangles as the independent
	// standalone WGPU renderer. RD's Vulkan viewport has positive height;
	// its top is clip y=-1, not OpenGL's top.
	const int vertices[6] = int[6](0,1,2,0,2,3);
	int index = vertices[gl_VertexIndex];
	vec2 points[4] = vec2[4](draw_params.p01.xy,draw_params.p01.zw,
		draw_params.p23.xy,draw_params.p23.zw);
	vec2 corners[4] = vec2[4](draw_params.uv.xy,draw_params.uv.xw,
		draw_params.uv.zw,draw_params.uv.zy);
	gl_Position = vec4(points[index]/draw_params.canvas.xy*2.0-1.0,0.0,1.0);
	texcoord = corners[index];
	opacity = draw_params.flags.x;
	ignore_source_alpha = draw_params.flags.y;
}
"""
const _FRAGMENT := """#version 450
layout(set=0,binding=0) uniform sampler2D native_texture;
layout(location=0) in vec2 texcoord;
layout(location=1) in float opacity;
layout(location=2) in float ignore_source_alpha;
layout(location=0) out vec4 color;
void main() {
	vec4 sampled = texture(native_texture,texcoord);
	float coverage = ignore_source_alpha > 0.5 ? 1.0 : sampled.a;
	color = vec4(sampled.rgb,coverage*opacity);
}
"""

# Format-1 or format-2 pixels into the native RGBX display. The original 7-bit signed
# lerp truncates, so fixed-function floating blend cannot reproduce it.
# For parameter 0 the two-pixel native branch copies exactly if both alphas
# are >=254; an odd clipped row's last pixel has its own scalar copy branch.
const _NATIVE_COLOR_FILTERS := """
// BGI1.656.2 Sprite property11: exact ARGB in-place temporary.
uint filter_word(sampler2D records,ivec2 at){
    uvec4 bytes=uvec4(round(texelFetch(records,at,0)*255.0));
    return bytes.x|(bytes.y<<8)|(bytes.z<<16)|(bytes.w<<24);
}
int signed16(int n){int bits=n&65535;return bits>=32768?bits-65536:bits;}
ivec4 filter_pixel(ivec4 pixel,uint kind,uint rgba,int strength){
    if(kind==3u && rgba==0u){
        if(strength==0 || pixel.a==0)return pixel;
        uint a=uint(pixel.a),dw=(256u-a)*a,total=a*256u+dw;
        // Distinct native black fade composes source over the existing
        // intermediate itself. Its DIV operands and products wrap u32.
        uint sc=((a*(256u-uint(strength)))<<16)/total,dc=(dw<<16)/total;
        return ivec4(uvec3((uvec3(pixel.rgb)*sc+uvec3(pixel.rgb)*dc)>>16)&uvec3(255),total>>8);
    }
    ivec4 c=ivec4((rgba>>16)&255u,(rgba>>8)&255u,rgba&255u,rgba>>24);
    int luma=77*pixel.r+150*pixel.g+29*pixel.b;
    int lanes=kind==5u?4:3;
    for(int lane=0;lane<lanes;lane++){
        int d=pixel[lane],t=c[lane],v=d;
        if(kind==1u)v=d+(signed16(((d^t)-d)*(signed16(strength)>>1))>>7);
        else if(kind==2u)v=d+(signed16((((luma*t)>>16)-d)*(strength>>1))>>7);
        else if(kind==3u)v=min((d*((256-strength)&65535)&65535)+(t*strength&65535),65535)>>8;
        else if(kind==4u)v=d+((t*strength&65535)>>8);
        else if(kind==5u)v=d-((t*strength&65535)>>8);
        pixel[lane]=clamp(v,0,255);
    }
    return pixel;
}
void filter_pair(inout ivec4 first,inout ivec4 second,bool paired,sampler2D records,int count){
    for(int i=0;i<count;i++){
        uint packed=filter_word(records,ivec2(0,i)),color=filter_word(records,ivec2(1,i));
        uint kind=(packed>>8)&255u;
        int strength=int(packed>>16);
        // XOR/colorize clear a fully transparent SSE pair (or odd tail)
        // but process both lanes of a mixed-alpha pair, preserving order.
        if((kind==1u||kind==2u)&&first.a==0&&(!paired||second.a==0)){
            first=ivec4(0);second=ivec4(0);
        }else{
            first=filter_pixel(first,kind,color,strength);
            if(paired)second=filter_pixel(second,kind,color,strength);
        }
    }
}
void filter_pair_rgb1(inout ivec4 first,inout ivec4 second,bool paired,sampler2D records,int count){
    for(int i=0;i<count;i++){
        uint packed=filter_word(records,ivec2(0,i)),color=filter_word(records,ivec2(1,i));
        uint kind=(packed>>8)&255u;int strength=int(packed>>16);
        if(kind==3u&&color==0u){
            int coverage=max(256-strength,0);
            first.rgb=(first.rgb*coverage)>>8;second.rgb=(second.rgb*coverage)>>8;
            if(strength!=0){first.a=0;second.a=0;}
        }else{
            first=filter_pixel(first,kind,color,strength);
            if(paired)second=filter_pixel(second,kind,color,strength);
        }
    }
}
"""

const _NATIVE_ARGB_DUAL := """
// BGI1.656.2 40D4A0 raw RCPPS profile, not the perspective Newton
// refinement. Integer RTE exactly emulates the native binary32 product
// and truncating conversion; all intermediates are bounded u32.
uint mix_profile_word(sampler2D profile,int bucket){
    uvec4 b=uvec4(round(texelFetch(profile,ivec2(bucket,0),0)*255.0));
    return b.x|(b.y<<8)|(b.z<<16)|(b.w<<24);
}
ivec4 native_argb_dual(ivec4 primary,ivec4 secondary,int mix_value,sampler2D profile){
    uint wp=uint((256-mix_value)*primary.a);
    uint total=wp+uint(mix_value*secondary.a);
    uint coeff=0u;
    if(wp!=0u&&total!=0u){
        int n=findMSB(total);
        uint bucket=((total<<uint(23-n))&0x7fffffu)>>11;
        uint sig=4096u+((mix_profile_word(profile,int(bucket))&0x7fffffu)>>11);
        uint numerator=wp*sig;
        int dropped_bits=max(findMSB(numerator)-23,0);
        if(dropped_bits>0){
            uint bits=uint(dropped_bits),q=numerator>>bits;
            uint remainder=numerator&((1u<<bits)-1u),half_value=1u<<(bits-1u);
            numerator=(q+uint(remainder>half_value||(remainder==half_value&&(q&1u)!=0u)))<<bits;
        }
        coeff=numerator>>uint(6+n);
    }
    return ivec4(clamp(secondary.rgb+(((primary.rgb-secondary.rgb)*int(coeff))>>7),ivec3(0),ivec3(255)),int(total>>8));
}
"""

const _LEGACY_RGB_ALPHA7 := """#version 450
layout(local_size_x=8,local_size_y=8,local_size_z=1) in;
layout(set=0,binding=0) uniform sampler2D source_image;
layout(rgba8,set=0,binding=1) uniform image2D target_image;
layout(set=0,binding=2) uniform sampler2D secondary_image;
layout(set=0,binding=3) uniform sampler2D coefficient_image;
layout(set=0,binding=4) uniform sampler2D filters;
layout(set=0,binding=5) uniform sampler2D mix_reciprocal;
layout(push_constant,std430) uniform Params { ivec4 dest; ivec4 src; ivec4 level; ivec4 axis; ivec4 axis_steps; ivec4 axis_bounds; } p;
""" + _NATIVE_ARGB_DUAL + """
ivec4 native_q4_lerp(ivec4 a,ivec4 b,int f) {return a+(((b-a)*f)>>4);}
ivec4 native_rgbx_source_texel(ivec2 at){
	ivec4 first=ivec4(floor(texelFetch(source_image,p.src.xy+at,0)*255.0+0.5));
	if(p.axis_bounds.w==3 || p.axis_bounds.w==4){
		ivec4 second=ivec4(floor(texelFetch(secondary_image,at,0)*255.0+0.5));
		// Original 40D2C0 mixes straight RGB1 bytes at the
		// source, not the mode1 premultiplied destination operation.
		first+=((second-first)*p.level.z)>>8;
	}else if(p.axis_bounds.w==11||p.axis_bounds.w==12){
		ivec4 second=ivec4(round(texelFetch(secondary_image,at,0)*255.0));
		first=native_argb_dual(first,second,p.level.z,mix_reciprocal);
	}
	return first;
}
ivec4 native_row_raw_texel(ivec2 at) {
	if(any(lessThan(at,ivec2(0)))||any(greaterThanEqual(at,p.src.zw))) return ivec4(0);
	return native_rgbx_source_texel(at);
}
ivec4 native_axis_texel(ivec2 at) {
	if(any(lessThan(at,ivec2(0)))||any(greaterThanEqual(at,p.axis_bounds.xy))) return ivec4(0);
	ivec4 sample_color;
	if(p.axis_bounds.w==2 || p.axis_bounds.w==4 || p.axis_bounds.w==12) {
		uvec4 encoded=uvec4(floor(texelFetch(coefficient_image,ivec2(0,at.y),0)*255.0+0.5));
		int offset=int(encoded.x|(encoded.y<<8)|(encoded.z<<16)|(encoded.w<<24));
		int left=(offset>>16)+at.x;
		sample_color=native_q4_lerp(native_row_raw_texel(ivec2(left,at.y)),native_row_raw_texel(ivec2(left+1,at.y)),(offset>>12)&15);
	} else {
		sample_color=native_rgbx_source_texel(at);
	}
	// Format1 promotes every in-bounds source/virtual texel to opaque
	// only after the row deformation; outside virtual taps are transparent.
	if(p.axis.z==1) sample_color.a=255;
	return sample_color;
}
ivec4 native_vector_texel(ivec2 at){
	ivec2 extent=p.axis_bounds.xy;
	if(p.axis.x==1&&(any(lessThan(at,ivec2(0)))||any(greaterThanEqual(at,extent))))return ivec4(0);
	int index=at.y*extent.x+at.x;
	if(index<0||index>=extent.x*extent.y)return ivec4(0);
	// Flag zero clips a flat allocation address; it does not wrap.
	ivec2 point=ivec2(index%extent.x,index/extent.x);
	return ivec4(floor(texelFetch(source_image,p.src.xy+point,0)*255.0+0.5));
}
int native_signed_word(uint lo,uint hi){return int((lo|(hi<<8))<<16)>>16;}
uvec4 native_vector_sample(ivec2 local){
	ivec2 point=p.src.zw+local;
	bool background=p.axis_bounds.w==7||p.axis_bounds.w==20;
	int map_extent_x=background?p.axis_steps.z:p.axis_bounds.x;
	int at=(point.y*map_extent_x+point.x)*2;
	int map_width=textureSize(secondary_image,0).x;
	uvec4 xy=uvec4(floor(texelFetch(secondary_image,ivec2(at%map_width,at/map_width),0)*255.0+0.5));
	at++;
	uvec2 phase_bytes=uvec2(floor(texelFetch(secondary_image,ivec2(at%map_width,at/map_width),0).rg*255.0+0.5));
	int phase=int(phase_bytes.r+(phase_bytes.g<<8));
	if(phase>=p.axis.y)return uvec4(0); // native producer proves every phase.
	int wave_width=textureSize(coefficient_image,0).x;
	uvec2 wave_bytes=uvec2(floor(texelFetch(coefficient_image,ivec2(phase%wave_width,phase/wave_width),0).rg*255.0+0.5));
	int wave=native_signed_word(wave_bytes.r,wave_bytes.g);
	ivec2 q=ivec2(native_signed_word(xy.r,xy.g),native_signed_word(xy.b,xy.a))*wave;
	ivec2 pos=(background?p.axis_steps.xy+local:point)+(q>>16);
	if(background&&p.axis.z==0) return uvec4(native_vector_texel(pos+((q>>15)&ivec2(1))));
	ivec2 f=(q>>12)&ivec2(15);
	ivec4 top=native_q4_lerp(native_vector_texel(pos),native_vector_texel(pos+ivec2(1,0)),f.x);
	ivec4 bottom=native_q4_lerp(native_vector_texel(pos+ivec2(0,1)),native_vector_texel(pos+ivec2(1,1)),f.x);
	return uvec4(native_q4_lerp(top,bottom,f.y));
}
uvec4 native_rgbx_sample(ivec2 local) {
	if(p.axis_bounds.w==5||p.axis_bounds.w==7||p.axis_bounds.w==20||p.axis_bounds.w==22)return native_vector_sample(local);
	if(p.axis_bounds.w==6||p.axis_bounds.w==14){
		// 40D2C0 RGB1 or named 40D4A0 ARGB cache, before the original final
		// bitmap mode. Both clip-aligned source receipts remain live.
		ivec4 a=ivec4(floor(texelFetch(source_image,p.src.xy+local,0)*255.0+0.5));
		ivec4 b=ivec4(floor(texelFetch(secondary_image,p.src.zw+local,0)*255.0+0.5));
		return p.axis_bounds.w==14 ? uvec4(native_argb_dual(a,b,p.level.z,mix_reciprocal)) : uvec4(a+(((b-a)*p.level.z)>>8));
	}
	if(p.axis_bounds.w==-2||p.axis_bounds.w==-3){
		// Native binary format-3 mask: each pixel selects the entire
		// ARGB word or zero, including hidden RGB. No graded alpha.
		uint mask_byte=uint(floor(texelFetch(secondary_image,p.src.zw+local,0).r*255.0+0.5));
		return mask_byte==0u ? uvec4(0) : uvec4(floor(texelFetch(source_image,p.src.xy+local,0)*255.0+0.5));
	}
	if(p.axis_bounds.w==-5){
		// 40BD20 promotion then 417310 in-place auxiliary mask. The
		// smaller clipped descriptor leaves the copied tail untouched.
		uvec4 s=uvec4(floor(texelFetch(source_image,p.src.xy+local,0)*255.0+0.5));
		if(p.axis.z==1)s.a=255u;
		if(local.x<p.axis.x&&local.y<p.axis.y){
			uvec4 m=uvec4(floor(texelFetch(secondary_image,p.src.zw+local,0)*255.0+0.5));
			s.a=(s.a*(p.axis.w==3?m.r:m.a))>>8u;
		}
		return s;
	}
	if(p.axis_bounds.w==-1||p.axis_bounds.w==-4){
		// 419500: format-2 intermediate sampled in-place by the final
		// destination blitter. Threshold zero clears hidden RGB too.
		if(p.level.z==0) return uvec4(0);
		uvec4 sample_color=uvec4(floor(texelFetch(source_image,p.src.xy+local,0)*255.0+0.5));
		int mask_byte=int(floor(texelFetch(secondary_image,p.src.zw+local,0).r*255.0+0.5));
		int cover=clamp((p.level.z<<p.axis.x)+p.level.z-(mask_byte<<p.axis.x),0,255);
		sample_color.a=p.axis.z==1 ? uint(cover) : (sample_color.a*uint(cover))>>8u;
		return sample_color;
	}
	if(p.axis_bounds.w==0 || p.axis_bounds.w==13 || p.axis_bounds.w==21 || (p.axis_bounds.w>=15&&p.axis_bounds.w<=18))
        return uvec4(floor(texelFetch(source_image,p.src.xy+local,0)*255.0+0.5));
	ivec2 q=p.axis.xy+local.x*p.axis_steps.xy+local.y*p.axis_steps.zw;
	if((p.axis_bounds.z&1)==1) {
		// Native 41BDF0/41A790: signed floor at each Q4 stage.
		ivec2 at=q>>16;
		ivec2 f=(q>>12)&ivec2(15);
		ivec4 top=native_q4_lerp(native_axis_texel(at),native_axis_texel(at+ivec2(1,0)),f.x);
		ivec4 bottom=native_q4_lerp(native_axis_texel(at+ivec2(0,1)),native_axis_texel(at+ivec2(1,1)),f.x);
		return uvec4(native_q4_lerp(top,bottom,f.y));
	}
	// Native nearest 41C410/41AE80: +0x8000 then signed shift.
	return uvec4(native_axis_texel((q+ivec2(32768))>>16));
}
uvec3 native_horizontal_tap(int x,int y){
	if(p.axis.y!=0)x=clamp(x,0,p.dest.z-1);
	else if(x<0||x>=p.dest.z)return uvec3(0);
	return uvec3(floor(texelFetch(source_image,p.src.xy+ivec2(x,y),0).rgb*255.0+0.5))>>1u;
}
void native_horizontal_filter(ivec2 lane){
	// Bounded 64-pixel row segments. Seed the exact sliding window
	// once, then add/remove one tap per subsequent pixel. No
	// secondary device, intermediate texture or per-pixel O(radius).
	int start=lane.x*64;
	if(start>=p.dest.z||lane.y>=p.dest.w)return;
	int radius=p.axis.x;
	uvec3 sum=uvec3(0);
	for(int i=-radius;i<=radius;i++)sum+=native_horizontal_tap(start+i,lane.y);
	int end=min(start+64,p.dest.z);
	for(int x=start;x<end;x++){
		ivec2 target=p.dest.xy+ivec2(x,lane.y);
		uvec4 d=uvec4(floor(imageLoad(target_image,target)*255.0+0.5));
		// Native unsigned high16 multiply then PACKUSWB.
		d.rgb=min(uvec3(255),((sum&uvec3(65535))*uint(p.axis.z))>>16u);
		imageStore(target_image,target,vec4(d)/255.0);
		sum-=native_horizontal_tap(x-radius,lane.y);
		sum+=native_horizontal_tap(x+radius+1,lane.y);
	}
}
uvec3 native_mosaic_average(uvec3 sum,uint count){
	uint coefficient=min(65535u,65536u/count+1u);
	return (sum*coefficient+coefficient+1u)>>16u;
}
void native_mosaic(ivec2 lane){
	// One invocation owns its disjoint destination block. Compute
	// each original source texel once; retain a 3-channel row sum,
	// then overwrite/mix the whole block. No CPU or full-frame
	// filtered intermediate and no cross-block writes.
	int block=p.axis.x;
	ivec2 start=lane*block;
	if(any(greaterThanEqual(start,p.dest.zw)))return;
	ivec2 extent=min(ivec2(block),p.dest.zw-start);
	ivec3 source;
	if(p.axis.y==0||block==1){
		source=ivec3(floor(texelFetch(source_image,p.src.xy+start,0).rgb*255.0+0.5));
	}else{
		uvec3 vertical=uvec3(0);
		for(int y=0;y<extent.y;y++){
			uvec3 row=uvec3(0);
			for(int x=0;x<extent.x;x++){
				row+=uvec3(floor(texelFetch(source_image,p.src.xy+start+ivec2(x,y),0).rgb*255.0+0.5));
			}
			vertical+=native_mosaic_average(row&uvec3(65535),uint(extent.x));
		}
		// The native PACKSSDW before the vertical multiply saturates
		// at signed 32767, not the unsigned 16-bit max.
		source=ivec3(native_mosaic_average(min(vertical,uvec3(32767)),uint(extent.y)));
	}
	int weight=block==1?p.axis.z>>1:p.axis.z;
	int shift=block==1?7:8;
	for(int y=0;y<extent.y;y++)for(int x=0;x<extent.x;x++){
		ivec2 target=p.dest.xy+start+ivec2(x,y);
		ivec4 before=ivec4(floor(imageLoad(target_image,target)*255.0+0.5));
		// Retain the full intermediate word through interpolation;
		// in rare high-value blocks the average is 256, not 255.
		before.rgb=clamp(source+(((before.rgb-source)*weight)>>shift),ivec3(0),ivec3(255));
		imageStore(target_image,target,vec4(before)/255.0);
	}
}
ivec2 native_displacement_words(sampler2D image,ivec2 point){
	uvec4 bytes=uvec4(floor(texelFetch(image,point,0)*255.0+0.5));
	return ivec2(native_signed_word(bytes.x,bytes.y),native_signed_word(bytes.z,bytes.w));
}
ivec2 native_wrap_words(ivec2 v){return ivec2(uvec2(v)<<16)>>16;}
ivec4 native_displacement_texel(ivec2 point){
	if(any(lessThan(point,ivec2(0)))||any(greaterThanEqual(point,p.dest.zw)))return ivec4(0);
	return ivec4(floor(texelFetch(source_image,p.src.xy+point,0)*255.0+0.5));
}
void native_displacement(ivec2 local){
	if(any(greaterThanEqual(local,p.dest.zw)))return;
	ivec2 point=p.src.zw+local;
	ivec2 first=native_displacement_words(secondary_image,point);
	int level=p.axis.x;
	bool linear=p.axis.y!=0;
	ivec2 delta;
	if(p.axis.z!=0){
		ivec2 second=native_displacement_words(coefficient_image,point);
		// The native two-map PMULHW subtracts full signed words
		// with wrap before the first arithmetic right shift.
		ivec2 q=native_wrap_words((first>>1)+((native_wrap_words(second-first)*(level<<7))>>16));
		delta=linear?q<<1:native_wrap_words(q+ivec2(4))>>3;
	}else if(linear){
		// Full endpoint keeps all four fractional bits. Weighted
		// one-map kernel quantizes to Q3, then expands to Q4.
		delta=level==256?first:((first*level)>>9)<<1;
	}else{
		delta=(first*level+ivec2(8))>>12;
	}
	ivec4 sampled;
	if(linear){
		ivec2 xy=local+(delta>>4),fraction=delta&ivec2(15);
		ivec4 top=native_q4_lerp(native_displacement_texel(xy),native_displacement_texel(xy+ivec2(1,0)),fraction.x);
		ivec4 bottom=native_q4_lerp(native_displacement_texel(xy+ivec2(0,1)),native_displacement_texel(xy+ivec2(1,1)),fraction.x);
		sampled=native_q4_lerp(top,bottom,fraction.y);
	}else sampled=native_displacement_texel(local+delta);
	ivec2 target=p.dest.xy+local;
	vec4 before=imageLoad(target_image,target);
	imageStore(target_image,target,vec4(vec3(sampled.rgb)/255.0,p.axis_bounds.w==19?1.0:before.a));
}
""" + _NATIVE_COLOR_FILTERS + """
void main() {
	ivec2 local=ivec2(gl_GlobalInvocationID.xy);
	if(p.level.w==260){native_horizontal_filter(local);return;}
	if(p.level.w==261){native_mosaic(local);return;}
	if(p.level.w==262){native_displacement(local);return;}
	if(any(greaterThanEqual(local,p.dest.zw))) return;
	ivec2 target=p.dest.xy+local;
	uvec4 s=native_rgbx_sample(local);
	int filter_count=p.axis_bounds.z>>8;
	int pair_x=local.x&~1;
	bool paired=pair_x+1<p.dest.z;
	uvec4 filtered_peer=uvec4(0);
	if(filter_count>0){
		ivec4 first=ivec4(native_rgbx_sample(ivec2(pair_x,local.y)));
		ivec4 second=paired?ivec4(native_rgbx_sample(ivec2(pair_x+1,local.y))):ivec4(0);
		if(p.axis_bounds.w==6&&p.level.y==1)filter_pair_rgb1(first,second,paired,filters,filter_count);
		else filter_pair(first,second,paired,filters,filter_count);
		s=uvec4((local.x&1)==0?first:second);
		filtered_peer=uvec4((local.x&1)==0?second:first);
	}
	uint coverage=uint(p.level.x);
	int operation=p.level.w;
	bool current_raw=(p.axis_bounds.w==13||p.axis_bounds.w==14||p.axis_bounds.w==-3||p.axis_bounds.w==-4||p.axis_bounds.w==-5||p.axis_bounds.w==22||p.axis_bounds.w==17||p.axis_bounds.w==18
		||((p.axis_bounds.z&2)==2&&(p.axis_bounds.w>=1&&p.axis_bounds.w<=4||p.axis_bounds.w==11||p.axis_bounds.w==12)));
	// FF p>=4 delegates to native mode0, not a fractional opacity.
	// Reuse its exact source1/2 and ARGB pair/odd-tail branches below.
	if(operation==2+0xff && p.level.x>=4 && p.axis_bounds.w!=10) {
		operation=0;
		coverage=256u;
	}
	uvec4 d=uvec4(floor(imageLoad(target_image,target)*255.0+0.5));
	if(operation==1) {
		// Native direct mode-1 two-ARGB source composition (40CE20). Both
		// source premultiplications truncate BEFORE mixing. Reconstructing
		// a straight-alpha cache here would change actual native RGB bytes.
		uvec4 t=uvec4(floor(texelFetch(secondary_image,p.src.zw+local,0)*255.0+0.5));
		int aw=int((s.a*coverage)>>8u);
		int bw=int((t.a*coverage)>>8u);
		ivec4 a=ivec4((ivec3(s.rgb)*aw)>>8,aw);
		ivec4 b=ivec4((ivec3(t.rgb)*bw)>>8,bw);
		ivec4 mixed=a+(((b-a)*p.level.z)>>8);
		if(mixed.a!=0) {
			d.rgb=uvec3(clamp(((ivec3(d.rgb)*(256-mixed.a))>>8)+mixed.rgb,ivec3(0),ivec3(255)));
			imageStore(target_image,target,vec4(d)/255.0);
		}
		return;
	}
	if(operation==263) {
		// Native direct binary mask (format3/ARGB2 -> RGBX). Unlike
		// ordinary raw0 pairs it never copies even opaque ARGB.
		uint gate=uint(floor(texelFetch(secondary_image,p.src.zw+local,0).r*255.0+0.5));
		int k=int(((s.a>>1u)*uint(256-p.level.x))>>8u);
		if(gate!=0u && k!=0){
			d.rgb=uvec3(clamp(ivec3(d.rgb)+(((ivec3(s.rgb)-ivec3(d.rgb))*k)>>7),ivec3(0),ivec3(255)));
			imageStore(target_image,target,vec4(d)/255.0);
		}
		return;
	}
	if(operation==259) {
		// 419090/419110/419300: explicitly wrapped native shift and
		// Q12 composite. Different from the format-2 intermediate.
		uint mask_byte=uint(floor(texelFetch(secondary_image,p.src.zw+local,0).r*255.0+0.5));
		uint threshold=uint(p.level.z);
		int cover=clamp(int((threshold<<p.axis.x)+threshold-(mask_byte<<p.axis.x)),0,256);
		int k=p.axis.z==1 ? cover>>1 : int((s.a*uint(cover))>>9u);
		int coeff=(k*(256-p.level.x))>>3;
		d.rgb=uvec3(clamp(ivec3(d.rgb)+(((ivec3(s.rgb)-ivec3(d.rgb))*coeff)>>12),ivec3(0),ivec3(255)));
		imageStore(target_image,target,vec4(d)/255.0);
		return;
	}
	if(operation==258) {
		// Original destination-anchored format-3 mask, source1→RGBX.
		// The immutable 256-entry table captures the native signed Q7,
		// Q8 and controlled Q12 coefficient quantization, including
		// double triangular table truncation. No pre-baked alpha image.
		uint mask_byte=uint(floor(texelFetch(secondary_image,p.src.zw+local,0).r*255.0+0.5));
		uvec2 encoded_coeff=uvec2(floor(texelFetch(coefficient_image,ivec2(mask_byte,0),0).rg*255.0+0.5));
		int coeff=int(encoded_coeff.r+encoded_coeff.g*256u);
		if(coeff>4096) return;
		d.rgb=uvec3(clamp(ivec3(d.rgb)+(((ivec3(s.rgb)-ivec3(d.rgb))*coeff)>>12),ivec3(0),ivec3(255)));
		imageStore(target_image,target,vec4(d)/255.0);
		return;
	}
	if(operation>=2) {
		// Exact mode-specific bitmap router, straight native integer RGBX.
		// Alias selectors invert the parameter before reaching the same kernel.
		int mode=operation-2;
		if(mode==5) mode=0xc0; // exact native dispatch alias, p already authoritative
		int intensity=p.level.x;
		bool backml16562=p.axis_bounds.w==10;
		if(backml16562 && mode==0xff && intensity>=4) {
			// Native mismatched copy only accepts opaque pairs (or odd tail).
			bool copy_rgb=p.level.y==1 || (s.a>=254u && ((local.x^1)>=p.dest.z ||
				native_rgbx_sample(ivec2(local.x^1,local.y)).a>=254u));
			if(copy_rgb) {d.rgb=s.rgb;imageStore(target_image,target,vec4(d)/255.0);}
			return;
		}
		if(backml16562 && p.level.y==2 && (mode==0x80 || mode==0xc0 || (mode==0xf0 && intensity==0))) {
			// The temporary is ARGB but the final target is RGBX. Native
			// mismatched copy clears; nonzero C0 is a true no-op.
			if(mode!=0xc0 || intensity==0){d.rgb=uvec3(0);imageStore(target_image,target,vec4(d)/255.0);}
			return;
		}
		if(mode==0x40 || mode==0x41) {
			// Source-qualified mask or unconditional covered-rectangle
			// clear. The display's fourth byte is not coverage.
			bool clear_pixel=mode==0x41 || (p.level.y==1 ? any(notEqual(s.rgb,uvec3(0))) :
				(intensity==0 ? s.a==255u : s.a!=0u));
			if(clear_pixel) {
				d.rgb=uvec3(0);
				imageStore(target_image,target,vec4(d)/255.0);
			}
			return;
		}
		if(mode==0xff) {
			if(intensity==0) d.rgb=uvec3(0,0,s.b);
			else if(intensity==1) d.rgb=uvec3(0,s.g,0);
			else if(intensity==2) d.rgb=uvec3(s.r,0,0);
			else if(intensity==3 && p.level.y==2) d.rgb=uvec3(s.a);
			else return; // format-1 fourth byte is not qualified
			imageStore(target_image,target,vec4(d)/255.0);
			return;
		}
		if(mode==0x80 || ((mode==0xf0 || mode==0xc0) && intensity==0)) {
			// The native copy router ignores object p. 2->RGBX copies
			// seven-bit premultiplied RGB, not source-over. The target's
			// fourth byte is unused; retain opaque presentation alpha.
			d.rgb=p.level.y==1 ? s.rgb : (s.rgb*(current_raw&&s.a>=254u ? 128u : s.a>>1u))>>7u;
			// The current known main-prefix affine writes normalized RGBX,
			// including zero RGB outside its owner snapshot.
			if(p.axis_bounds.w==19||p.axis_bounds.w==20) d.a=255u;
			imageStore(target_image,target,vec4(d)/255.0);
			return;
		}
		if(mode==0xc0 || mode==0xc1) {
			// C0 source1 fades RGB toward black. Source2 first fades
			// the source RGB, then composites with signed Q7 alpha.
			// C1 (literal white colour) requires equal bitmap formats
			// and shifts only AFTER adding the full white contribution.
			if(mode==0xc1) {
				if(p.level.y!=1) return;
				d.rgb=(s.rgb*uint(256-intensity)+uvec3(255*intensity))>>8u;
			} else {
				uvec3 faded=(s.rgb*uint(256-intensity))>>8u;
				if(p.level.y==1) d.rgb=faded;
				else {
					if(s.a<2u) return;
					ivec3 dv=ivec3(d.rgb);
					d.rgb=uvec3(dv+(((ivec3(faded)-dv)*(current_raw&&s.a>=254u ? 128 : int(s.a>>1u)))>>7));
				}
			}
			imageStore(target_image,target,vec4(d)/255.0);
			return;
		}
		if(mode==0xf0) {
			// p0 used native copy above; p256 does nothing. Positive p
			// interpolates raw channels (even for ARGB) with signed Q7.
			if(intensity>=256) return;
			ivec3 sv=ivec3(s.rgb), dv=ivec3(d.rgb);
			d.rgb=uvec3(clamp(sv+(((dv-sv)*(intensity>>1))>>7),ivec3(0),ivec3(255)));
			imageStore(target_image,target,vec4(d)/255.0);
			return;
		}
		if(mode>=0x21 && mode<=0x27) {
			const int aliases[7]=int[7](2,3,4,6,7,8,9);
			mode=aliases[mode-0x21];intensity=256-intensity;
		}
		bool rgb=p.level.y==1;
		if(intensity==0 || (!rgb && !backml16562 && !current_raw && s.a<2u && mode!=7)) return;
		if(backml16562 && !rgb && intensity==256 && (mode==2||mode==3)) return;
		int k=rgb ? intensity>>1 : (int(s.a>>1u)*intensity)>>8;
		ivec3 sv=ivec3(s.rgb), dv=ivec3(d.rgb), out_rgb=dv;
		ivec3 weighted=rgb ? (sv*intensity)>>8 : (sv*k)>>7;
		if(mode==2) out_rgb=dv+weighted;
		else if(mode==3 && !rgb) out_rgb=dv-weighted;
		else if(mode==4) {
			if(rgb) out_rgb=dv+(((sv-ivec3(256))*k*(dv*2))>>16);
			else out_rgb=dv+((((sv*dv)>>8)-dv)*k>>7);
		} else if(mode==6) {
			if((backml16562||current_raw) && !rgb) weighted=(sv*((int(s.a)*intensity)>>8))>>8;
			out_rgb=dv+weighted-((dv*weighted)>>8);
		}
		else if(mode==7 && !rgb) out_rgb=(dv*(256-((int(s.a)*intensity)>>8)))>>8;
		else if(mode==8 || mode==9) {
			ivec3 mask=mode==8 ? dv : sv;
			ivec3 low=(sv*dv)>>7;
			if(backml16562||current_raw){
				ivec3 high=2*(sv+dv)-ivec3(255)-low;
				ivec3 overlay=mix(low,high,greaterThan(mask,ivec3(127)));
				out_rgb=rgb ? dv+(((overlay-dv)*intensity)>>8) :
					dv+(((overlay-dv)*((int(s.a)*intensity)>>4))>>12);
			}else{
				ivec3 high=ivec3(255)-(((ivec3(256)-sv)*(ivec3(256)-dv))>>7);
				ivec3 overlay=clamp(mix(low,high,greaterThan(mask,ivec3(127))),ivec3(0),ivec3(255));
				out_rgb=dv+(((overlay-dv)*k)>>7);
			}
		}
		d.rgb=uvec3(clamp(out_rgb,ivec3(0),ivec3(255)));
		imageStore(target_image,target,vec4(d)/255.0);
		return;
	}
    if(p.axis_bounds.w>=15&&p.axis_bounds.w<=18){
        ivec3 src=ivec3(s.rgb),dst=ivec3(d.rgb),value=dst;
        int parameter=256-int(coverage);
        if(p.axis_bounds.w==15){
            // 4108E0: alpha lane is the any-valid-tap witness,
            // not original RGBX alpha. Direct interpolation is Q8.
            if(s.a==0u)return;
            value=src+(((dst-src)*parameter)>>8);
        }else if(p.axis_bounds.w==16){
            // 410C20 direct ARGB projector uses full sample alpha,
            // Q15 signed PMULHW, not the Q7 bitmap/paired alpha LUT.
            int weight=(int(s.a)*int(coverage))>>1;
            value=dst+(((src-dst)*weight)>>15);
        }else if(p.axis_bounds.w==17){
            // 40B6B0 temporary format1 final (including cleared texels).
            value=src+(((dst-src)*(parameter>>1))>>7);
        }else{
            // Current 1.656.2 format2 temporary uses global 408550
            // saturation at p0, but scaled parameters use floor Q7.
            int weight=coverage==256u?(s.a>=254u?128:int(s.a>>1u)):int(((s.a>>1u)*coverage)>>8u);
            value=dst+(((src-dst)*weight)>>7);
        }
        d.rgb=uvec3(clamp(value,ivec3(0),ivec3(255)));
        imageStore(target_image,target,vec4(d)/255.0);return;
    }
	if(p.level.y==1) {
		// Native RGB -> RGB parameter branch interpolates from SOURCE
		// toward the destination with floor((256-coverage)/2), not the
		// straight-alpha source weights used by ARGB.
		int w=int((256u-coverage)>>1u);
		// 419bf0 has a distinct odd destination tail on a nearest out-of-
		// range sample. Format1 in-bounds samples carry alpha255 as receipt.
		if(p.axis_bounds.w==8 && p.axis_bounds.z==0 && ((p.dest.z&1)!=0)
			&& local.x==p.dest.z-1 && s.a==0u && coverage<256u){
			d.rgb=uvec3(0u);imageStore(target_image,target,vec4(d)/255.0);return;
		}
		d.rgb=uvec3(clamp(ivec3(s.rgb)+(((ivec3(d.rgb)-ivec3(s.rgb))*w)>>7),ivec3(0),ivec3(255)));
		if(p.axis_bounds.w==21)d.a=255u;
		imageStore(target_image,target,vec4(d)/255.0);
		return;
	}

	if(p.axis_bounds.w!=0 && p.axis.w==1) {
		// Native direct scaled nearest 41AE80 / bilinear 41A790: alpha7=127 selects
		// the separate full-strength LUT entry, irrespective of peer.
		int w=((s.a>=254u ? 128 : int(s.a>>1u))*int(coverage))>>8;
		d.rgb=uvec3(clamp(ivec3(d.rgb)+(((ivec3(s.rgb)-ivec3(d.rgb))*w)>>7),ivec3(0),ivec3(255)));
		imageStore(target_image,target,vec4(d)/255.0);
		return;
	}
	if(s.a<2u) return;
	bool copy_rgb=false;
	if(coverage==256u && s.a>=254u) {
		int peer=local.x^1;
		copy_rgb=current_raw || peer>=p.dest.z || (filter_count>0?filtered_peer.a:native_rgbx_sample(ivec2(peer,local.y)).a)>=254u;
	}
	// Original BackML 419900 fully covered ARGB p0 copies only
	// qualifying opaque pairs/odd tail. Its mixed-alpha pair is a true
	// no-op, unlike the scaled direct LUT or ordinary Sprite router.
	if(p.axis_bounds.w==9 && coverage==256u && !copy_rgb) return;
	if(copy_rgb) d.rgb=s.rgb;
	else {
		int w=int(((s.a>>1u)*coverage)>>8u);
		ivec3 delta=(ivec3(s.rgb)-ivec3(d.rgb))*w;
		d.rgb=uvec3(clamp(ivec3(d.rgb)+(delta>>7),ivec3(0),ivec3(255)));
	}
	// The fourth byte of an RGBX destination has no source-alpha semantics.
	// Keep the resident presentation alpha unchanged, never normalize RGB by it.
	imageStore(target_image,target,vec4(d)/255.0);
}
"""

## Native perspective uses sequential f32 horizontal recurrence, not an
## affine inverse matrix. One invocation owns one disjoint raster row.
## Use the measured instruction profile, non-contracting Newton step,
## signed Q15 interpolation and source-specific cropped direct/temporary output.
const _PERSPECTIVE := """#version 450
layout(local_size_x=8,local_size_y=1,local_size_z=1) in;
layout(set=0,binding=0) uniform sampler2D source_image;
layout(rgba8,set=0,binding=1) uniform writeonly image2D intermediate;
layout(set=0,binding=2) uniform sampler2D rows;
layout(set=0,binding=3) uniform sampler2D reciprocal;
layout(set=0,binding=4) uniform sampler2D deformation;
layout(set=0,binding=5) uniform sampler2D secondary;
layout(set=0,binding=6) uniform sampler2D filters;
layout(push_constant,std430) uniform Params { ivec4 source; ivec4 target; ivec4 mix_params; ivec4 crop; } p;
""" + _NATIVE_ARGB_DUAL + """
uint word(sampler2D image,ivec2 at){
    uvec4 b=uvec4(round(texelFetch(image,at,0)*255.0));
    return b.x|(b.y<<8)|(b.z<<16)|(b.w<<24);
}
float value(int x,int y){return uintBitsToFloat(word(rows,ivec2(x,y)));}
ivec4 fetch_raw(ivec2 at){
    if(any(lessThan(at,ivec2(0)))||any(greaterThanEqual(at,p.source.zw)))return ivec4(0);
    ivec4 first=ivec4(round(texelFetch(source_image,at+p.source.xy,0)*255.0));
    if(p.mix_params.x!=0){
        ivec4 second=ivec4(round(texelFetch(secondary,at,0)*255.0));
        if(p.mix_params.x==2)first=native_argb_dual(first,second,p.mix_params.y,reciprocal);
        else first+=((second-first)*p.mix_params.y)>>8;
    }
    return first;
}
ivec4 fetch_source(ivec2 at){
    // Same native pre-projection Q4 virtual source as mode5. The
    // projective Q15 sampler sees its bytes, not a CPU raster.
    int width=p.target.w>0?p.target.w:p.source.z;
    if(any(lessThan(at,ivec2(0)))||any(greaterThanEqual(at,ivec2(width,p.source.w))))return ivec4(0);
    ivec4 color;
    if(p.target.w>0){
        int offset=int(word(deformation,ivec2(0,at.y)));
        int left=at.x+(offset>>16);
        ivec4 a=fetch_raw(ivec2(left,at.y)),b=fetch_raw(ivec2(left+1,at.y));
        color=a+(((b-a)*((offset>>12)&15))>>4);
    }else color=fetch_raw(at);
    return color;
}
ivec4 lerp15(ivec4 a,ivec4 b,int f){return a+(((b-a)*f)>>15);}
""" + _NATIVE_COLOR_FILTERS + """
ivec4 perspective_sample(vec3 coord){
        uint bits=floatBitsToUint(coord.x);
        uint exponent=(bits>>23)&255u;
        uint bucket=(bits&0x7fffffu)>>11;
        uint mantissa=word(reciprocal,ivec2(int(bucket),0))&0x7fffffu;
        precise float r=uintBitsToFloat(((253u-exponent)<<23)|mantissa);
        precise float squared=r*r;
        precise float correction=squared*coord.x;
        precise float inverse=(r+r)-correction;
        precise vec2 uv=inverse*coord.yz;
        precise vec2 fixed_uv=uv*65536.0;
        ivec2 q=ivec2(roundEven(fixed_uv));
        ivec2 base=q>>16, f=(q&65535)>>1;
        ivec4 top=lerp15(fetch_source(base),fetch_source(base+ivec2(1,0)),f.x);
        ivec4 bottom=lerp15(fetch_source(base+ivec2(0,1)),fetch_source(base+ivec2(1,1)),f.x);
        ivec4 sampled=clamp(lerp15(top,bottom,f.y),ivec4(0),ivec4(255));
        if(p.mix_params.w==1&&p.target.z==1){
            int width=p.target.w>0?p.target.w:p.source.z;
            sampled.a=(base.x>=-1&&base.x<width&&base.y>=-1&&base.y<p.source.w)?255:0;
        }
        return sampled;
}
void main(){
    int row=int(gl_GlobalInvocationID.x);
    if(row>=p.target.y)return;
    int original_y=row+p.crop.y;
    int y=original_y+1;
    int raw_left=int(word(rows,ivec2(0,y))),raw_right=int(word(rows,ivec2(1,y)));
    bool covered=original_y>=p.crop.z&&original_y<p.crop.w&&raw_left<=raw_right;
    int left=covered?raw_left-p.crop.x:0,right=covered?raw_right-p.crop.x:-1;
    covered=covered&&left<p.target.x&&right>=0;
    precise vec3 coord=vec3(value(2,y),value(3,y),value(4,y));
    precise vec3 row_delta=vec3(value(5,y),value(6,y),value(7,y));
    int first_visible=max(p.crop.z,p.crop.y)+1;
    precise vec3 delta=p.mix_params.w==1?row_delta:
        (first_visible<=p.crop.w?vec3(value(5,first_visible),value(6,first_visible),value(7,first_visible)):vec3(0));
    if(covered&&left<1){
        precise vec3 rebase=row_delta*float(left);
        coord=coord-rebase;
    }
    if(p.mix_params.z>0){
        // Full temporary rows establish native transparent pairs/odd tails.
        // Sample each covered coordinate sequentially, then apply all slots
        // to the pair in registers, without any additional image pass.
        for(int x=0;x<p.target.x;x+=2){
            bool paired=x+1<p.target.x;
            ivec4 first=ivec4(0),second=ivec4(0);
            if(covered&&x>=left&&x<=right){first=perspective_sample(coord);coord=coord+delta;}
            if(paired&&covered&&x+1>=left&&x+1<=right){second=perspective_sample(coord);coord=coord+delta;}
            if(p.target.z==1){
                // Native same-format RGB1 filters do not inspect alpha
                // pairs. Color-zero kind3 is a distinct saturating fade.
                filter_pair_rgb1(first,second,paired,filters,p.mix_params.z);
            }else filter_pair(first,second,paired,filters,p.mix_params.z);
            imageStore(intermediate,ivec2(x,row),vec4(first)/255.0);
            if(paired)imageStore(intermediate,ivec2(x+1,row),vec4(second)/255.0);
        }
        return;
    }
    if(!covered)return;
    for(int x=max(left,0);x<=min(right,p.target.x-1);x++){
        imageStore(intermediate,ivec2(x,row),vec4(perspective_sample(coord))/255.0);
        coord=coord+delta;
    }
}

"""


const _PREFIX_GRADIENT := """#version 450
// Current BGI 1.656.2 ordinary main RGBX prefix gradient, H zero/clamp.
// Each invocation owns one row, using the exact byte-halved sliding sum.
// The caller must provide a distinct immutable snapshot of its own target;
// no texture upload or read-after-write alias is valid.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
layout(set = 0, binding = 0) uniform sampler2D source_prefix;
layout(rgba8, set = 0, binding = 1) uniform writeonly image2D output_rgbx;
layout(push_constant, std430) uniform Parameters {
    ivec2 extent;
    uint radius;
    uint clamp_edges;
} p;
uvec3 half_sample(int x, int y) {
    if (p.clamp_edges != 0u) x = clamp(x, 0, p.extent.x - 1);
    else if (x < 0 || x >= p.extent.x) return uvec3(0u);
    return uvec3(round(texelFetch(source_prefix, ivec2(x,y),0).rgb * 255.0)) >> 1u;
}
void main() {
    int y = int(gl_GlobalInvocationID.x);
    if (y >= p.extent.y || p.extent.x <= 0 || p.radius == 0u ||
        p.radius > 256u || p.clamp_edges > 1u) return;
    int r = int(min(p.radius,255u));
    uint count = uint(2*r+1);
    uint reciprocal = (131072u + 2u*count) / count;
    uvec3 sum = uvec3(0u);
    for (int x=-r; x<=r; ++x) sum += half_sample(x,y);
    for (int x=0; x<p.extent.x; ++x) {
        uvec3 rgb = min((sum*reciprocal)>>16u,uvec3(255u));
        // The shared main target normalizes its X lane to opaque.
        imageStore(output_rgbx,ivec2(x,y),vec4(vec3(rgb)/255.0,1.0));
        if (x+1<p.extent.x) {
            sum -= half_sample(x-r,y);
            sum += half_sample(x+r+1,y);
        }
    }
}
"""

var _rd: RenderingDevice
var _cache: _Cache
var _batch: _Batch
var _cache_epoch: RefCounted
var _shader := RID()
var _legacy_shader := RID()
var _legacy_pipeline := RID()
var _perspective_shader := RID()
var _perspective_pipeline := RID()
var _prefix_gradient_shader := RID()
var _prefix_gradient_pipeline := RID()
var _transient: _Transient
# Native feedback history uses the existing sealed transient versions. It is
# committed only by the exact owning scene handoff, never by a draw receipt.
var _feedback_versions:Dictionary={}
var _feedback_pending:Dictionary={}
var _pipelines: Dictionary = {}


static func _fail(message: String) -> Dictionary:
	return {"ok":false,"error":message}


func _owns_context() -> bool:
	return is_instance_valid(_rd) and RenderingServer.is_on_render_thread() \
		and _rd == RenderingServer.get_rendering_device() and _cache != null \
		and _cache_epoch != null and _cache_epoch == _cache.borrow_context(_rd,_batch)


func initialize(device: RenderingDevice, cache: _Cache, batch: _Batch) -> Dictionary:
	if _rd != null or not is_instance_valid(device) or not RenderingServer.is_on_render_thread() \
			or device != RenderingServer.get_rendering_device() or batch == null \
			or not batch.is_main_graph() or cache == null:
		return _fail("Affine executor requires the caller's exact main render owner")
	_cache_epoch = cache.borrow_context(device,batch)
	if _cache_epoch == null: return _fail("Affine executor refused a foreign texture cache")
	_rd = device
	_cache = cache
	_batch = batch
	_transient = _Transient.new(device,batch,cache)
	var source := RDShaderSource.new()
	source.source_vertex = _VERTEX
	source.source_fragment = _FRAGMENT
	var spirv := _rd.shader_compile_spirv_from_source(source)
	if spirv == null or not spirv.compile_error_vertex.is_empty() or not spirv.compile_error_fragment.is_empty():
		var reason := "No SPIR-V" if spirv == null else spirv.compile_error_vertex + spirv.compile_error_fragment
		dispose()
		return _fail("Affine hardware shader rejected: "+reason)
	_shader = _rd.shader_create_from_spirv(spirv)
	if not _shader.is_valid():
		dispose()
		return _fail("Affine hardware shader unavailable")
	return {"ok":true}


func _pipeline_for(format: int, blend: String) -> RID:
	var key := str(format)+":"+blend
	if _pipelines.has(key): return _pipelines[key]
	var attachment := RDPipelineColorBlendStateAttachment.new()
	attachment.enable_blend = blend != "replace"
	attachment.write_r = true
	attachment.write_g = true
	attachment.write_b = true
	attachment.write_a = true
	attachment.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_SRC_ALPHA
	attachment.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
	attachment.color_blend_op = RenderingDevice.BLEND_OP_ADD
	attachment.src_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	attachment.dst_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
	attachment.alpha_blend_op = RenderingDevice.BLEND_OP_ADD
	if blend == "additive" or blend == "subtractive":
		attachment.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
		if blend == "subtractive": attachment.color_blend_op = RenderingDevice.BLEND_OP_REVERSE_SUBTRACT
	elif blend == "constant_interpolation":
		attachment.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_CONSTANT_COLOR
		attachment.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_CONSTANT_COLOR
		attachment.src_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_CONSTANT_ALPHA
		attachment.dst_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_CONSTANT_ALPHA
	var color := RDPipelineColorBlendState.new()
	color.attachments = [attachment]
	var dynamic := RenderingDevice.DYNAMIC_STATE_BLEND_CONSTANTS if blend == "constant_interpolation" else 0
	var pipeline := _rd.render_pipeline_create(_shader,format,-1,RenderingDevice.RENDER_PRIMITIVE_TRIANGLES,
		RDPipelineRasterizationState.new(),RDPipelineMultisampleState.new(),
		RDPipelineDepthStencilState.new(),color,dynamic)
	if pipeline.is_valid(): _pipelines[key] = pipeline
	return pipeline


func _retire_unused_uniforms(uniforms: Array[RID]) -> void:
	# No draw list used these resources yet.
	for uniform: RID in uniforms:
		if uniform.is_valid(): _rd.free_rid(uniform)


## Caller supplies its own checked attachment and closes the batch. No
## attachment generation advances until the owner marks a recorded list.
func record(framebuffer: RID, clear: Color, draws: Array[Dictionary], textures: Dictionary,
		target := RID(), targets: _Targets = null, logical_size := Vector2i.ZERO, generation := 0) -> Dictionary:
	if not _owns_context() or not framebuffer.is_valid() or not _shader.is_valid() \
			or not _batch.owns_global_graph(_rd) or not _batch.reserve_draw_count(draws.size()):
		return _fail("Invalid affine attachment, batch owner or command budget")
	for draw: Dictionary in draws:
		if _is_legacy(draw):
			if targets == null: return _fail("Legacy RGBX alpha requires the caller's exact storage attachment")
			var storage := targets.storage_attachment(target,framebuffer)
			if not storage.is_valid(): return _fail("Legacy RGBX alpha requires color/storage RGBA8 support")
			return _record_mixed(framebuffer,storage,clear,draws,textures,targets,logical_size,generation)
	var format := _rd.framebuffer_get_format(framebuffer)
	var uniforms: Array[RID] = []
	var by_sample: Dictionary = {}
	var draw_pipelines: Array[RID] = []
	var draw_uniforms: Array[RID] = []
	# Resolve every real pipeline/source before the target is cleared. A
	# failure cannot publish a partially drawn image as a successful frame.
	for draw: Dictionary in draws:
		var pipeline := _pipeline_for(format,draw.blend)
		var sample_key := String(draw.key)+(":linear" if draw.linear else ":nearest")
		var uniform: RID = by_sample.get(sample_key,RID())
		if not uniform.is_valid():
			var descriptor: RDUniform = _cache.sampled_base_uniform(0,draw.key,textures,draw.linear)
			if descriptor != null:
				uniform = _rd.uniform_set_create([descriptor],_shader,0)
				if uniform.is_valid():
					uniforms.append(uniform)
					by_sample[sample_key] = uniform
		if not pipeline.is_valid() or not uniform.is_valid():
			_retire_unused_uniforms(uniforms)
			return _fail("Affine source texture or blend pipeline unavailable")
		draw_pipelines.append(pipeline)
		draw_uniforms.append(uniform)
	var clears := PackedColorArray([clear])
	var list := _rd.draw_list_begin(framebuffer,RenderingDevice.DRAW_CLEAR_COLOR_0,clears)
	if list <= 0:
		_retire_unused_uniforms(uniforms)
		return _fail("Could not start owned affine render list")
	for i in draws.size():
		var draw: Dictionary = draws[i]
		_rd.draw_list_bind_render_pipeline(list,draw_pipelines[i])
		_rd.draw_list_bind_uniform_set(list,draw_uniforms[i],0)
		_rd.draw_list_enable_scissor(list,Rect2(draw.scissor))
		_rd.draw_list_set_push_constant(list,draw.constants,draw.constants.size())
		if draw.blend == "constant_interpolation":
			var opacity: float = draw.opacity
			_rd.draw_list_set_blend_constants(list,Color(opacity,opacity,opacity,opacity))
		_rd.draw_list_draw(list,false,1,6)
	_rd.draw_list_end()
	if not _batch.recorded_draw_list(framebuffer,uniforms,draws.size()):
		# Main graph owns deferred deletion even after this list closed.
		_retire_unused_uniforms(uniforms)
		return _fail("Affine list was not retained by its command owner")
	return {"ok":true}


static func _is_prefix(draw:Dictionary)->bool:
	return draw.blend in ["native_rgbx_prefix_gradient","native_rgbx_prefix_affine","native_rgbx_prefix_displacement","native_rgbx_prefix_ripple","native_rgbx_prefix_feedback"]


func begin_feedback_frame(roster:Dictionary,size:Vector2i)->bool:
	if not _owns_context() or not _batch.owns_global_graph(_rd) or not _feedback_pending.is_empty():return false
	var next:Dictionary={}
	for owner:Variant in roster:
		var prior:Dictionary=_feedback_versions.get(owner,{})
		if not prior.is_empty() and prior.epoch==roster[owner] and prior.size==size:
			if not _transient.owns_version(prior.lease):return false
			next[owner]=prior
	_feedback_pending={"roster":roster,"next":next,"allocations":{},"seen":{},"staged":{},"size":size}
	return true


func _prepare_feedback(draw:Dictionary,size:Vector2i)->Dictionary:
	if _feedback_pending.is_empty() or _feedback_pending.size!=size:return {}
	var owner:int=draw.feedback_owner
	if _feedback_pending.roster.get(owner)!=draw.feedback_epoch or _feedback_pending.seen.has(owner):return {}
	_feedback_pending.seen[owner]=true
	var prior:Dictionary=_feedback_pending.next.get(owner,{})
	var source:RefCounted=prior.get("lease")
	if source==null:
		var blank:=_transient.create_cleared(size,Color(0,0,0,0))
		if not blank.is_valid():return {}
		_feedback_pending.allocations[blank]=null
		source=_transient.seal(blank)
		if source==null:return {}
		_feedback_pending.allocations[blank]=source
	var candidate:=_transient.create_cleared(size,Color.BLACK)
	if not candidate.is_valid():return {}
	_feedback_pending.allocations[candidate]=null
	return {"source":source,"candidate":candidate}


func _record_feedback(draw:Dictionary,receipt:Dictionary,owner:_Targets,target:RID,framebuffer:RID,size:Vector2i,generation:int)->bool:
	var candidate:RID=receipt.candidate
	if not _transient.snapshot_resident_prefix(owner,target,framebuffer,size,generation,candidate):return false
	var token:=_transient.seal(candidate)
	if token==null:return false
	_feedback_pending.allocations[candidate]=token
	if not _transient.can_stage(token):return false
	_feedback_pending.staged[draw.feedback_owner]=token
	_feedback_pending.next[draw.feedback_owner]={"epoch":draw.feedback_epoch,"lease":token,"size":size}
	return true


func stage_feedback_frame()->bool:
	if _feedback_pending.is_empty() or not _batch.owns_global_graph(_rd):return false
	for token:RefCounted in _feedback_pending.staged.values():
		if not _transient.can_stage(token):return false
	# Blank initial inputs are frame-owned only; all candidates remain sealed
	# provisional until the existing scene transaction decides their lifetime.
	for rid:RID in _feedback_pending.allocations.keys():
		var token:RefCounted=_feedback_pending.allocations[rid]
		if token!=null and token in _feedback_pending.staged.values():continue
		if not (_transient.retire_version(token) if token!=null else _transient.retire(rid)):return false
		_feedback_pending.allocations.erase(rid)
	return true


func abort_feedback_frame()->void:
	if _feedback_pending.is_empty():return
	for rid:RID in _feedback_pending.allocations:
		var token:RefCounted=_feedback_pending.allocations[rid]
		if token!=null:_transient.retire_version(token)
		else:_transient.retire(rid)
	_feedback_pending={}


func finalize_feedback_frame(accepted:bool)->Dictionary:
	if _feedback_pending.is_empty() or not _owns_context() or _batch.owns_active_frame(_rd):return {}
	var pending:=_feedback_pending
	var produced:int=pending.staged.size()
	var reused:int=pending.next.size()-produced
	var retiring:int=_feedback_versions.size()-reused
	var ok:=true
	if accepted:
		# Check every old owner and candidate before any publication.
		for prior:Dictionary in _feedback_versions.values():
			if not _transient.owns_version(prior.lease):ok=false
		for token:RefCounted in pending.staged.values():
			if not _transient.can_publish(token):ok=false
		if ok:
			for token:RefCounted in pending.staged.values():
				if not _transient.publish(token):ok=false;break
		if ok:
			for owner:Variant in _feedback_versions:
				var prior:Dictionary=_feedback_versions[owner]
				if pending.next.get(owner,{})!=prior:_transient.retire_version(prior.lease)
			_feedback_versions=pending.next
			_feedback_pending={}
	if not accepted or not ok:abort_feedback_frame()
	return {"ok":ok,"published_versions":produced if accepted and ok else 0,
		"discarded_versions":produced if not accepted or not ok else 0,
		"reused_versions":reused if accepted and ok else 0,
		"retired_versions":retiring if accepted and ok else 0,"retained_versions":_feedback_versions.size()}


func feedback_version_count()->int:return _feedback_versions.size()


static func _is_legacy(draw: Dictionary) -> bool:
	return _is_prefix(draw) or draw.blend in ["legacy_rgb_alpha7","legacy_rgbx_arithmetic","legacy_rgbx_copy_interpolation","legacy_rgbx_fade","legacy_rgbx_mask_channel","legacy_rgbx_transition","legacy_rgbx_masked","legacy_rgbx_sprite_mask","legacy_rgbx_binary_argb_gate"]


func _initialize_legacy_pipeline() -> bool:
	if _legacy_pipeline.is_valid(): return true
	var source := RDShaderSource.new()
	source.source_compute = _LEGACY_RGB_ALPHA7
	var spirv := _rd.shader_compile_spirv_from_source(source)
	if spirv == null or not spirv.compile_error_compute.is_empty(): return false
	_legacy_shader = _rd.shader_create_from_spirv(spirv)
	if _legacy_shader.is_valid(): _legacy_pipeline = _rd.compute_pipeline_create(_legacy_shader)
	return _legacy_pipeline.is_valid()


func _initialize_perspective_pipeline() -> bool:
	if _perspective_pipeline.is_valid():return true
	var source:=RDShaderSource.new()
	source.source_compute=_PERSPECTIVE
	var spirv:=_rd.shader_compile_spirv_from_source(source)
	if spirv==null or not spirv.compile_error_compute.is_empty():return false
	_perspective_shader=_rd.shader_create_from_spirv(spirv)
	if _perspective_shader.is_valid():_perspective_pipeline=_rd.compute_pipeline_create(_perspective_shader)
	return _perspective_pipeline.is_valid()


func _prepare_perspective(draw:Dictionary,textures:Dictionary)->Dictionary:
	var receipt:Dictionary=draw.perspective
	var extent:Vector2i=receipt.extent
	var raw:=_cache.sampled_base_uniform(0,draw.key,textures,false)
	var rows:=_cache.sampled_base_uniform(2,receipt.rows,textures,false)
	var reference:=_cache.sampled_base_uniform(3,receipt.reciprocal,textures,false)
	var deform:=_cache.sampled_base_uniform(4,receipt.deform,textures,false)
	var second:=_cache.sampled_base_uniform(5,receipt.secondary,textures,false)
	var filters:=_cache.sampled_base_uniform(6,receipt.filters,textures,false)
	if raw==null or rows==null or reference==null or deform==null or second==null or filters==null:return {}
	var target:=_transient.create_cleared(extent,Color(0,0,0,0))
	if not target.is_valid():return {}
	var output:=_transient.storage_uniform(1,target,extent)
	var uniform:=_rd.uniform_set_create([raw,output,rows,reference,deform,second,filters],_perspective_shader,0) if output!=null else RID()
	if not uniform.is_valid():
		_transient.retire(target)
		return {}
	return {"target":target,"extent":extent,"uniform":uniform,"constants":receipt.constants,"recorded":false}


func _retire_perspectives(prepasses:Dictionary)->void:
	for receipt:Dictionary in prepasses.values():
		if not receipt.recorded:
			var unused:Array[RID]=[receipt.uniform]
			_retire_unused_uniforms(unused)
		_transient.retire(receipt.target)
	prepasses.clear()


func _record_perspectives(prepasses:Dictionary)->bool:
	for receipt:Dictionary in prepasses.values():
		if not _batch.reserve_upload(0):return false
		var commands:=_rd.compute_list_begin()
		if commands<=0:return false
		_rd.compute_list_bind_compute_pipeline(commands,_perspective_pipeline)
		_rd.compute_list_bind_uniform_set(commands,receipt.uniform,0)
		_rd.compute_list_set_push_constant(commands,receipt.constants,receipt.constants.size())
		_rd.compute_list_dispatch(commands,ceili(float(receipt.extent.y)/8.0),1,1)
		_rd.compute_list_end()
		var uploads:Array[RID]=[]
		_batch.recorded_dispatch(receipt.uniform,uploads,0,receipt.target)
		receipt.recorded=true
	return true


## Ordinary draws still use the one normal list. A mixed plan closes its
## raster segments around exact destination-dependent bitmap dispatches; RD's
## main graph owns the color/storage resource transitions and all leases.
func _initialize_prefix_gradient_pipeline() -> bool:
	if _prefix_gradient_pipeline.is_valid():return true
	var source:=RDShaderSource.new()
	source.source_compute=_PREFIX_GRADIENT
	var spirv:=_rd.shader_compile_spirv_from_source(source)
	if spirv==null or not spirv.compile_error_compute.is_empty():return false
	_prefix_gradient_shader=_rd.shader_create_from_spirv(spirv)
	if _prefix_gradient_shader.is_valid():_prefix_gradient_pipeline=_rd.compute_pipeline_create(_prefix_gradient_shader)
	return _prefix_gradient_pipeline.is_valid()


func _retire_mixed_sources(prepasses:Dictionary, scratch:RID)->void:
	_retire_perspectives(prepasses)
	if scratch.is_valid():_transient.retire(scratch)


func _record_mixed(framebuffer: RID, target: RID, clear: Color, draws: Array[Dictionary], textures: Dictionary, owner:_Targets, logical_size:Vector2i, generation:int) -> Dictionary:
	var leading_clear := 1 if _is_legacy(draws[0]) else 0
	var projectors:=0
	var gradients:=0
	var prefix_ops:=0
	var feedback_ops:=0
	for draw:Dictionary in draws:
		if draw.has("perspective"):projectors+=1
		if draw.blend=="native_rgbx_prefix_gradient":gradients+=1
		if _is_prefix(draw):prefix_ops+=1
		if draw.blend=="native_rgbx_prefix_feedback":feedback_ops+=1
	# A feedback effect records its actual output copy and at most two
	# initial clears (one candidate, one blank prior), in this same batch.
	if not _batch.reserve_draw_count(draws.size()+leading_clear+2*projectors+prefix_ops+2*feedback_ops+(1 if prefix_ops>feedback_ops else 0)) or not _initialize_legacy_pipeline() \
			or (projectors>0 and not _initialize_perspective_pipeline()):
		return _fail("Legacy RGBX alpha pipeline or command budget unavailable")
	var scratch:=RID()
	if prefix_ops>0:
		if owner==null or not owner.prefix_attachment_valid(target,framebuffer,logical_size,generation,_batch) \
				or (gradients>0 and not _initialize_prefix_gradient_pipeline()):
			return _fail("Exact main prefix operation owner or pipeline unavailable")
		if prefix_ops>feedback_ops:
			scratch=_transient.create_cleared(logical_size,Color.BLACK)
			if not scratch.is_valid():return _fail("Shared immutable main prefix scratch unavailable")
	var format := _rd.framebuffer_get_format(framebuffer)
	var prepared: Array[RID] = []
	var pipelines: Array[RID] = []
	var prepasses:Dictionary={}
	var feedback:Dictionary={}
	# Preflight every uniform and pipeline, including the exact owned storage
	# image, before recording the first clear. No partial frame is published.
	for draw: Dictionary in draws:
		if _is_prefix(draw):
			var gradient:bool=draw.blend=="native_rgbx_prefix_gradient"
			var stateful:bool=draw.blend=="native_rgbx_prefix_feedback"
			var history:Dictionary={}
			if stateful:
				history=_prepare_feedback(draw,logical_size)
				if history.is_empty():
					_retire_unused_uniforms(prepared)
					_retire_mixed_sources(prepasses,scratch)
					return _fail("Exact native feedback history unavailable")
				feedback[prepared.size()]=history
			var sampled:=_transient.sampled_version_uniform(0,history.source,logical_size,false) if stateful else _transient.sampled_uniform(0,scratch,logical_size,false)
			var dest:=RDUniform.new()
			dest.uniform_type=RenderingDevice.UNIFORM_TYPE_IMAGE
			dest.binding=1
			dest.add_id(target)
			var descriptors:Array[RDUniform]=[sampled,dest]
			if not gradient:
				# The shared integer shader's other bindings are
				# inactive unless this is an exact displacement map. Bind this same immutable
				# snapshot, never an unrelated texture or the write target.
				for binding in range(2,6):
					if draw.blend in ["native_rgbx_prefix_displacement","native_rgbx_prefix_ripple"] and binding in [2,3]:
						descriptors.append(_cache.sampled_base_uniform(binding,draw.map_key if binding==2 else draw.second_key,textures,false))
					elif stateful:descriptors.append(_transient.sampled_version_uniform(binding,history.source,logical_size,false))
					else:descriptors.append(_transient.sampled_uniform(binding,scratch,logical_size,false))
			var prefix_uniform:=RID()
			if not descriptors.has(null):
				prefix_uniform=_rd.uniform_set_create(descriptors,_prefix_gradient_shader if gradient else _legacy_shader,0)
			if not prefix_uniform.is_valid():
				_retire_unused_uniforms(prepared)
				_retire_mixed_sources(prepasses,scratch)
				return _fail("Exact main prefix snapshot binding unavailable")
			prepared.append(prefix_uniform)
			pipelines.append(_prefix_gradient_pipeline if gradient else _legacy_pipeline)
			continue
		var legacy := _is_legacy(draw)
		var pipeline := _legacy_pipeline if legacy else _pipeline_for(format,draw.blend)
		var source: RDUniform = null
		if draw.has("perspective"):
			var prepass:=_prepare_perspective(draw,textures)
			if prepass.is_empty():
				_retire_unused_uniforms(prepared)
				_retire_mixed_sources(prepasses,scratch)
				return _fail("Exact projective intermediate unavailable")
			prepasses[prepared.size()]=prepass
			source=_transient.sampled_uniform(0,prepass.target,prepass.extent,false)
		else:source=_cache.sampled_base_uniform(0,draw.key,textures,false if legacy else draw.linear)
		var uniform := RID()
		if pipeline.is_valid() and source != null:
			var descriptors: Array[RDUniform] = [source]
			if legacy:
				var destination := RDUniform.new()
				destination.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				destination.binding = 1
				destination.add_id(target)
				descriptors.append(destination)
				var second: RDUniform = _cache.sampled_base_uniform(2,draw.secondary,textures,false)
				if second == null:
					_retire_unused_uniforms(prepared)
					_retire_mixed_sources(prepasses,scratch)
					return _fail("Exact RGBX second source unavailable")
				descriptors.append(second)
				var coefficients: RDUniform = _cache.sampled_base_uniform(3,draw.get("coefficient",draw.key),textures,false)
				if coefficients == null:
					_retire_unused_uniforms(prepared)
					_retire_mixed_sources(prepasses,scratch)
					return _fail("Exact RGBX coefficient source unavailable")
				descriptors.append(coefficients)
				var filters:RDUniform=_cache.sampled_base_uniform(4,draw.get("filters",draw.key),textures,false)
				if filters==null:
					_retire_unused_uniforms(prepared)
					_retire_mixed_sources(prepasses,scratch)
					return _fail("Exact RGBX color filter coefficients unavailable")
				descriptors.append(filters)
				var mix_profile:RDUniform=_cache.sampled_base_uniform(5,draw.get("mix_reciprocal",draw.key),textures,false)
				if mix_profile==null:
					_retire_unused_uniforms(prepared)
					_retire_mixed_sources(prepasses,scratch)
					return _fail("Exact native ARGB mixed source profile unavailable")
				descriptors.append(mix_profile)
			uniform = _rd.uniform_set_create(descriptors,_legacy_shader if legacy else _shader,0)
		if not uniform.is_valid():
			_retire_unused_uniforms(prepared)
			_retire_mixed_sources(prepasses,scratch)
			return _fail("Mixed affine draw source or pipeline unavailable")
		prepared.append(uniform)
		pipelines.append(pipeline)
	# Record these independent source-only prepasses after all final
	# source bindings preflight, before the first visible clear.
	if not _record_perspectives(prepasses):
		_retire_unused_uniforms(prepared)
		_retire_mixed_sources(prepasses,scratch)
		return _fail("Exact projective source pass was not recorded")
	if prefix_ops>0 and not owner.begin_prefix_frame(target,framebuffer,logical_size,generation,_batch):
		_retire_unused_uniforms(prepared)
		_retire_mixed_sources(prepasses,scratch)
		return _fail("Exact prefix gradient target generation expired")
	var index := 0
	var needs_clear := true
	while index < draws.size() or needs_clear:
		if needs_clear or (index < draws.size() and not _is_legacy(draws[index])):
			var start := index
			var list := _rd.draw_list_begin(framebuffer,RenderingDevice.DRAW_CLEAR_COLOR_0 if needs_clear else RenderingDevice.DRAW_DEFAULT_ALL,
				PackedColorArray([clear]) if needs_clear else PackedColorArray())
			if list <= 0:
				_retire_unused_uniforms(prepared.slice(index))
				_retire_mixed_sources(prepasses,scratch)
				return _fail("Could not open mixed owned raster segment")
			needs_clear = false
			var segment_uniforms: Array[RID] = []
			while index < draws.size() and not _is_legacy(draws[index]):
				var draw: Dictionary = draws[index]
				_rd.draw_list_bind_render_pipeline(list,pipelines[index])
				_rd.draw_list_bind_uniform_set(list,prepared[index],0)
				_rd.draw_list_enable_scissor(list,Rect2(draw.scissor))
				_rd.draw_list_set_push_constant(list,draw.constants,draw.constants.size())
				if draw.blend == "constant_interpolation":
					var o: float = draw.opacity
					_rd.draw_list_set_blend_constants(list,Color(o,o,o,o))
				_rd.draw_list_draw(list,false,1,6)
				segment_uniforms.append(prepared[index])
				index += 1
			_rd.draw_list_end()
			if not _batch.recorded_draw_list(framebuffer,segment_uniforms,index-start):
				_retire_unused_uniforms(prepared.slice(start))
				_retire_mixed_sources(prepasses,scratch)
				return _fail("Mixed raster segment was not retained by its owner")
		else:
			var draw: Dictionary = draws[index]
			var gradient:bool=draw.blend=="native_rgbx_prefix_gradient"
			var prefix:bool=_is_prefix(draw)
			if prefix and not feedback.has(index) and not _transient.snapshot_resident_prefix(owner,target,framebuffer,logical_size,generation,scratch):
				_retire_unused_uniforms(prepared.slice(index))
				_retire_mixed_sources(prepasses,scratch)
				return _fail("Exact main prefix copy failed")
			if not _batch.reserve_upload(0):
				_retire_unused_uniforms(prepared.slice(index))
				_retire_mixed_sources(prepasses,scratch)
				return _fail("Legacy RGBX alpha dispatch budget unavailable")
			var commands := _rd.compute_list_begin()
			if commands <= 0:
				_retire_unused_uniforms(prepared.slice(index))
				_retire_mixed_sources(prepasses,scratch)
				return _fail("Could not open exact legacy RGBX dispatch")
			_rd.compute_list_bind_compute_pipeline(commands,pipelines[index])
			_rd.compute_list_bind_uniform_set(commands,prepared[index],0)
			_rd.compute_list_set_push_constant(commands,draw.constants,draw.constants.size())
			if gradient:
				_rd.compute_list_dispatch(commands,ceili(float(logical_size.y)/64.0),1,1)
			else:
				var extent: Vector2i = draw.scissor.size
				var span: int=draw.get("compute_span",1)
				var rows: int=draw.get("compute_rows",1)
				_rd.compute_list_dispatch(commands,ceili(float(extent.x)/float(8*span)),ceili(float(extent.y)/float(8*rows)),1)
			_rd.compute_list_end()
			var uploads: Array[RID] = []
			_batch.recorded_dispatch(prepared[index],uploads,0,target if prefix else RID())
			if feedback.has(index) and not _record_feedback(draw,feedback[index],owner,target,framebuffer,logical_size,generation):
				_retire_unused_uniforms(prepared.slice(index+1))
				_retire_mixed_sources(prepasses,scratch)
				return _fail("Exact native feedback output history copy failed")
			index += 1
	_retire_mixed_sources(prepasses,scratch)
	return {"ok":true}

func dispose() -> void:
	if not is_instance_valid(_rd) or not RenderingServer.is_on_render_thread() \
			or _rd != RenderingServer.get_rendering_device():
		return
	for pipeline: RID in _pipelines.values():
		if pipeline.is_valid(): _rd.free_rid(pipeline)
	_pipelines.clear()
	if _legacy_pipeline.is_valid(): _rd.free_rid(_legacy_pipeline)
	if _legacy_shader.is_valid(): _rd.free_rid(_legacy_shader)
	_legacy_pipeline = RID()
	_legacy_shader = RID()
	if _perspective_pipeline.is_valid():_rd.free_rid(_perspective_pipeline)
	if _perspective_shader.is_valid():_rd.free_rid(_perspective_shader)
	_perspective_pipeline=RID()
	_perspective_shader=RID()
	if _prefix_gradient_pipeline.is_valid():_rd.free_rid(_prefix_gradient_pipeline)
	if _prefix_gradient_shader.is_valid():_rd.free_rid(_prefix_gradient_shader)
	_prefix_gradient_pipeline=RID()
	_prefix_gradient_shader=RID()
	if _transient!=null:_transient.dispose()
	_feedback_pending={}
	_feedback_versions={}
	_transient=null
	if _shader.is_valid(): _rd.free_rid(_shader)
	_shader = RID()
	_batch = null
	_cache = null
	_cache_epoch = null
	_rd = null
