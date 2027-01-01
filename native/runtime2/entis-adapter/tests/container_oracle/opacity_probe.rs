#[path="opacity_reference.rs"]
mod opacity_reference;
use std::io::{self,BufRead};
fn dec(s:&str)->Vec<u8>{s.as_bytes().chunks_exact(2).map(|p|u8::from_str_radix(std::str::from_utf8(p).unwrap(),16).unwrap()).collect()}
fn main(){
 let mut count=0;let mut rational_differences=0;let mut stored=0;let mut bitmap=0;
 for l in io::stdin().lock().lines().map_while(Result::ok){
  let p=l.split('\t').collect::<Vec<_>>();
  if p[0]=="STORE" {
   assert_eq!(p.len(),3);
   let t=p[1].parse::<u32>().unwrap(); assert_eq!(t,stored);
   assert_eq!(dec(p[2]),[1,64,200,(((256-t)*255+128)/256)as u8]); stored+=1;
   continue;
  }
  if p[0]=="BMP" {
   assert_eq!(p.len(),6);
   let d:[u8;4]=dec(p[1]).try_into().unwrap();
   let c:[u8;4]=dec(p[2]).try_into().unwrap();
   let n=p[3].parse::<u32>().unwrap();let q=p[4].parse::<u32>().unwrap();
   let t=bitmap%257;
   assert_eq!(c[3],(((256-t)*255+128)/256)as u8);
   let a=(f64::from(f32::from(c[3])/255.0)*f64::from(n)/f64::from(q))as f32;
   assert_eq!(opacity_reference::source_over(d,c,a.to_bits()).as_slice(),dec(p[5]).as_slice(),"bitmap mismatch {l}");
   bitmap+=1;continue;
  }
  assert_eq!(p[0],"OP");assert_eq!(p.len(),6);
  let d:[u8;4]=dec(p[1]).try_into().unwrap();
  let c=dec(p[2]);let n=p[3].parse::<u64>().unwrap();let q=p[4].parse::<u64>().unwrap();let got=dec(p[5]);
  let src=[c[0],c[1],c[2],255];
  let actual=opacity_reference::source_over(d,src,((n as f64/q as f64)as f32).to_bits());
  assert_eq!(actual.as_slice(),got.as_slice(),"source mismatch {l}");
  let alpha=u64::from(d[3])*(q-n)+255*n;
  let round=|v:u64,d:u64|((2*v+d)/(2*d))as u8;
  let mut rational=[0u8;4];
  for i in 0..3{rational[i]=round(u64::from(d[i])*u64::from(d[3])*(q-n)+u64::from(c[i])*255*n,alpha);}
  rational[3]=round(alpha,q);
  if rational!=actual{rational_differences+=1;}
  count+=1;
 }
 assert_eq!(count,98_304);assert_eq!(rational_differences,20);assert_eq!(stored,257);assert_eq!(bitmap,98_304);
 println!("ENTIS_SOURCE_OPACITY_PROBE=PASS cases={count} rational_differences={rational_differences} stored_alpha={stored} bitmap_cases={bitmap}");
}
