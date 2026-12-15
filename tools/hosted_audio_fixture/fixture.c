/* Generated tone only; no game input or resources. */
#define _WIN32_WINNT 0x0600
#include <windows.h>
#include <mmsystem.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>

int main(void) {
    enum {
        rate = 44100, frames = 9 * rate / 2,
        pilot_end = 3 * rate / 2, tone_start = 2 * rate, trailing = rate / 2
    };
    int16_t *pcm = calloc((size_t)frames * 2, sizeof(*pcm));
    if (pcm == NULL) return 2;
    /* The recorder can miss the beginning of an idle stream. A distinct,
       unscored pilot keeps this single stream active before the required
       quiet lead, 440 Hz test tone, and quiet tail. */
    for (int i = 0; i < pilot_end; ++i) {
        int16_t value = (int16_t)(9000 * sin(6.283185307179586 * 880 * i / rate));
        pcm[2*i] = pcm[2*i+1] = value;
    }
    for (int i = tone_start; i < frames - trailing; ++i) {
        int16_t value = (int16_t)(9000 * sin(6.283185307179586 * 440 * i / rate));
        pcm[2*i] = pcm[2*i+1] = value;
    }
    WAVEFORMATEX format = {WAVE_FORMAT_PCM, 2, rate, rate * 4, 4, 16, 0};
    HWAVEOUT stream = NULL;
    WAVEHDR block = {0};
    block.lpData = (char*)pcm;
    block.dwBufferLength = (DWORD)((size_t)frames * 2 * sizeof(*pcm));
    if (waveOutOpen(&stream, WAVE_MAPPER, &format, 0, 0, CALLBACK_NULL) != MMSYSERR_NOERROR) {
        free(pcm);
        return 3;
    }
    int result = 4;
    int prepared = waveOutPrepareHeader(stream, &block, sizeof(block)) == MMSYSERR_NOERROR;
    if (prepared && waveOutWrite(stream, &block, sizeof(block)) == MMSYSERR_NOERROR) {
        ULONGLONG until = GetTickCount64() + 7500;
        while (!(block.dwFlags & WHDR_DONE) && GetTickCount64() < until) Sleep(10);
        if (block.dwFlags & WHDR_DONE) result = 0;
    }
    waveOutReset(stream);
    if (prepared && waveOutUnprepareHeader(stream, &block, sizeof(block)) != MMSYSERR_NOERROR) result = 5;
    if (waveOutClose(stream) != MMSYSERR_NOERROR) result = 5;
    free(pcm);
    return result;
}
