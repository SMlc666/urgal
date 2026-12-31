extends RefCounted

## Conservative dispatch windows only: coverage/UV/effects remain in the
## existing shader at absolute pixel centres. The affine helper corresponds
## to quantized Q8 TL,TR,BR,BL triangles with ordinary f32 edge arithmetic;
## it never pretends a numerically uncertain triangle is an ideal polygon.
const _F32_EDGE_ERROR := 1.0 / 1048576.0 # 16 * f32 unit roundoff


static func _bounded(lo: Vector2, hi: Vector2, margin: float, scissor: Rect2i) -> Rect2i:
	if not is_finite(margin) or margin < 0.0 or margin > 1000000.0:
		return scissor
	# One further pixel covers quantization, pixel-centre comparison and
	# the bounded f32 rectangle endpoint addition. Dispatch padding is
	# intersected with the already exact integer native scissor.
	var l := maxi(scissor.position.x, floori(float(lo.x)-margin)-1)
	var t := maxi(scissor.position.y, floori(float(lo.y)-margin)-1)
	var r := mini(scissor.end.x, ceili(float(hi.x)+margin)+1)
	var b := mini(scissor.end.y, ceili(float(hi.y)+margin)+1)
	# Keep a real dispatch for degenerate/offscreen/ambiguous geometry;
	# the original shader owns no-op admission and command ordering.
	return Rect2i(l,t,r-l,b-t) if r>l and b>t else scissor


static func rectangle(rect: PackedFloat32Array, scissor: Rect2i) -> Rect2i:
	if rect.size()!=4 or rect[2]<=0.0 or rect[3]<=0.0: return scissor
	for value: float in rect:
		if not is_finite(value) or absf(value)>1000000.0: return scissor
	# Inputs are already f32; the exact scalar sum is within 2e6 so
	# even its f32 rounding (and Vector2 representation) is <1 pixel.
	return _bounded(Vector2(rect[0],rect[1]),Vector2(float(rect[0])+float(rect[2]),float(rect[1])+float(rect[3])),0.0,scissor)


static func _edge(a: Vector2, b: Vector2, q: Vector2) -> float:
	# Scalar doubles, not Vector2 float cross products. For Q8 points
	# within ±32768, integer products/difference fit in 53 exact bits.
	return (float(q.x)-float(a.x))*(float(b.y)-float(a.y))-(float(q.y)-float(a.y))*(float(b.x)-float(a.x))


static func _edge_error(a: Vector2, b: Vector2, q_lo: Vector2, q_hi: Vector2) -> float:
	var dx := maxf(absf(float(q_lo.x)-float(a.x)),absf(float(q_hi.x)-float(a.x)))
	var dy := maxf(absf(float(q_lo.y)-float(a.y)),absf(float(q_hi.y)-float(a.y)))
	# Bound all finite shader edge terms over the scissor. Four rounded
	# operations (difference, product, subtraction; possible contraction
	# only reduces this bound) fit within this generous 16u estimate.
	return _F32_EDGE_ERROR*(dx*absf(float(b.y)-float(a.y))+dy*absf(float(b.x)-float(a.x)))+1.0e-9


static func _triangle_margin(a: Vector2, b: Vector2, c: Vector2, q_lo: Vector2, q_hi: Vector2, span: float) -> float:
	var area := _edge(a,b,c)
	if absf(area)<=_edge_error(a,b,c,c):
		return INF # sign/degenerate coverage not qualified
	if area<0.0:
		var swap := b
		b=c
		c=swap
		area=-area
	# If the shader accepts a pixel, each true barycentric edge is at
	# least -E_i. Their exact values sum to area. Thus barycentric
	# extrapolation beyond a coordinate extremum cannot exceed
	# span * sum(E_i)/area. Keep that entire enlarged rectangle.
	var total_error := _edge_error(b,c,q_lo,q_hi)+_edge_error(c,a,q_lo,q_hi)+_edge_error(a,b,q_lo,q_hi)
	return span*total_error/area


static func quad(corners: PackedFloat32Array, scissor: Rect2i) -> Rect2i:
	if corners.size()!=8: return scissor
	var points: Array[Vector2]=[]
	var lo:=Vector2.INF
	var hi:=-Vector2.INF
	for i in range(0,8,2):
		var point:=Vector2(corners[i],corners[i+1])
		if not point.is_finite() or absf(point.x)>1000000.0 or absf(point.y)>1000000.0:return scissor
		points.append(point)
		lo=lo.min(point)
		hi=hi.max(point)
	var a:=points[0]
	var b:=points[1]
	var c:=points[2]
	var d:=points[3]
	# Common text/sprite quads: exact axis-aligned sides, even reflected
	# or swapped axes. Quantizing equal coordinates preserves equality.
	# A rejected exterior horizontal/vertical edge has one zero term;
	# its finite nonzero product cannot round to the opposite sign.
	if (a.y==b.y and c.y==d.y and a.x==d.x and b.x==c.x) or (a.x==b.x and c.x==d.x and a.y==d.y and b.y==c.y):
		return _bounded(lo,hi,0.0,scissor)
	# General affine: require exact quantized points in a bounded domain.
	# Half ties have implementation-dependent GLSL round direction.
	lo=Vector2.INF
	hi=-Vector2.INF
	for i in points.size():
		var point:=points[i]
		if absf(point.x)>32768.0 or absf(point.y)>32768.0: return scissor
		var x:=float(point.x)*256.0
		var y:=float(point.y)*256.0
		if x-floorf(x)==0.5 or y-floorf(y)==0.5: return scissor
		point=Vector2(roundf(x)/256.0,roundf(y)/256.0)
		points[i]=point
		lo=lo.min(point)
		hi=hi.max(point)
	var q_lo:=Vector2(scissor.position)+Vector2(0.5,0.5)
	var q_hi:=Vector2(scissor.end)-Vector2(0.5,0.5)
	var span:=maxf(float(hi.x)-float(lo.x),float(hi.y)-float(lo.y))
	var margin:=maxf(_triangle_margin(points[0],points[1],points[2],q_lo,q_hi,span),
		_triangle_margin(points[0],points[2],points[3],q_lo,q_hi,span))
	return _bounded(lo,hi,margin,scissor)
