"""Reduce 44.1 kHz stereo signed LE PCM from the private test sink, never a microphone."""
import array
import hashlib
import math
import sys

FRAME_BYTES=4
FRAMES_PER_BLOCK=4410
BLOCK_BYTES=FRAMES_PER_BLOCK*FRAME_BYTES

class MixerSummary:
    def __init__(self):
        self.pending=bytearray()
        self.blocks=0

    def feed(self, data):
        self.pending.extend(data)
        while len(self.pending)>=BLOCK_BYTES:
            raw=bytes(self.pending[:BLOCK_BYTES])
            del self.pending[:BLOCK_BYTES]
            pcm=array.array("h")
            pcm.frombytes(raw)
            if sys.byteorder!="little":
                pcm.byteswap()
            self.blocks+=1
            yield {"block":self.blocks,"frames":FRAMES_PER_BLOCK,"rate":44100,
                   "sha256":hashlib.sha256(raw).hexdigest(),
                   "peak":max(map(abs,pcm)),
                   "rms":round(math.sqrt(sum(s*s for s in pcm)/len(pcm)),3),
                   "nonzero_samples":sum(s!=0 for s in pcm)}
