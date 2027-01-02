extends SceneTree
# Generated neutral byte-state Color.blend observations, no game resources.
func _initialize():
 var img=Image.create(1,1,false,Image.FORMAT_RGBA8)
 for k in range(98304):
  var seed:int=(k*2654435761)&0xffffffff
  var d=PackedByteArray([seed&255,(seed>>8)&255,(seed>>16)&255,(seed>>24)&255])
  seed=(seed*1664525+1013904223)&0xffffffff
  var c=PackedByteArray([seed&255,(seed>>8)&255,(seed>>16)&255])
  var op:int=1+(k%255)
  var denom:int=256
  if k%3==1:
   op=op*(1+((k*131)%255))
   denom=65536
  img.set_data(1,1,false,Image.FORMAT_RGBA8,d)
  var src=Color(float(c[0])/255.0,float(c[1])/255.0,float(c[2])/255.0,float(op)/denom)
  img.set_pixel(0,0,img.get_pixel(0,0).blend(src))
  print("OP\t",d.hex_encode(),"\t",c.hex_encode(),"\t",op,"\t",denom,"\t",img.get_data().hex_encode())
 # Source FillRect writes RGBA8; source bitmap blend reads that stored
 # byte, not the original native transparency fraction.
 var bitmap=Image.create(1,1,false,Image.FORMAT_RGBA8)
 for t in range(257):
  bitmap.fill_rect(Rect2i(0,0,1,1),Color(1.0/255.0,64.0/255.0,200.0/255.0,1.0-float(t)/256.0))
  print("STORE\t",t,"\t",bitmap.get_data().hex_encode())
 for k in range(98304):
  var seed:int=(k*2654435761)&0xffffffff
  var d=PackedByteArray([seed&255,(seed>>8)&255,(seed>>16)&255,(seed>>24)&255])
  seed=(seed*1664525+1013904223)&0xffffffff
  var t:int=k%257
  bitmap.fill_rect(Rect2i(0,0,1,1),Color(float(seed&255)/255.0,float((seed>>8)&255)/255.0,float((seed>>16)&255)/255.0,1.0-float(t)/256.0))
  var b=bitmap.get_data()
  var n:int=256
  var q:int=256
  if k%3==1:
   n=1+((k*131)%255)
  elif k%3==2:
   n=(1+(k%255))*(1+((k*131)%255))
   q=65536
  img.set_data(1,1,false,Image.FORMAT_RGBA8,d)
  var color=bitmap.get_pixel(0,0)
  color.a *= float(n)/q
  if n==q:
   img.blend_rect(bitmap,Rect2i(0,0,1,1),Vector2i.ZERO)
  elif color.a>0.0:
   img.set_pixel(0,0,img.get_pixel(0,0).blend(color))
  print("BMP\t",d.hex_encode(),"\t",b.hex_encode(),"\t",n,"\t",q,"\t",img.get_data().hex_encode())
 quit()
