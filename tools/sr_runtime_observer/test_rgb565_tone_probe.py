import unittest
from PIL import Image
from rgb565_tone_probe import expand,inspect

class ToneProbeTest(unittest.TestCase):
    def test_every_rgb565_word(self):
        def rgb(w):
            return expand(w>>11,5), expand((w>>5)&63,6), expand(w&31,5)
        base=Image.new("RGB",(256,256));base.putdata([rgb(w) for w in range(65536)])
        ref=Image.new("RGB",(256,256));ref.putdata([rgb((w&0xF7DE)>>1) for w in range(65536)])
        self.assertEqual(inspect(ref,base,(0,0,256,256))["exact_after_half_black_rgb565"],65536)
        ref.putpixel((44,17),(255,255,255))
        self.assertEqual(inspect(ref,base,(0,0,256,256))["exact_after_half_black_rgb565"],65535)

    def test_requires_actual_roi_and_matching_color_mode(self):
        rgb=Image.new("RGB",(2,2))
        with self.assertRaises(ValueError):
            inspect(rgb,rgb,(1,1,3,3))
        with self.assertRaises(ValueError):
            inspect(rgb,Image.new("RGBA",(2,2)),(0,0,2,2))

if __name__=="__main__":
    unittest.main()
