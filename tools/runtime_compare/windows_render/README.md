# Windows virtual render endpoint smoke

This is a one-time endpoint evaluation on an ephemeral Windows Server runner.
It uses [VB-Audio's official unmodified evaluation package](https://vb-audio.com/Cable/),
without redistribution, repackaging, or including it in Urgal's installer. The
vendor's [download-and-test terms and distribution information](https://shop.vb-audio.com/en/win-apps/11-vb-cable.html)
are separate from long-running server use/licensing. No purchase or persistent
installation is made here.

The stock Windows kernel trust policy must validate Microsoft's hardware catalog
and the x64 driver membership before SetupAPI creates the device. No test signing,
trust store import, forced driver rank, security changes, remote audio, or network
audio. The normal Audio and Endpoint Builder services can start only for the job.
A request to reboot, install failure, or missing default endpoint stops the test.

After registration, enumerate render endpoints through MMDevice. Incomplete or
unexpected vendor-pair observations are non-accepting enumeration-settle states,
within the existing two bounded 24×500 ms observation phases. A single service
refresh is allowed only after identifying exactly one present signed-hardware-ID
media devnode reporting PnP problem zero. A persistent duplicate or any other
non-accepted final state still fails. Changed aggregate observations are logged
without device identifiers, so a subsequent actual run can establish whether the
enumeration really settled. The exact endpoint pair and active standard pin
remain mandatory. Select only a unique,
active, identified VB-CABLE input; account defaults are set for Console and Multimedia
on this disposable runner only. The [Windows shell selection interface](https://github.com/SunshineStream/Sunshine/blob/master/src/platform/windows/PolicyConfig.h)
is not a documented Windows SDK contract; it is not used to enable, override, or
fabricate an unavailable endpoint. The official
[MMDevice default query](https://learn.microsoft.com/en-us/windows/win32/api/mmdeviceapi/nf-mmdeviceapi-immdeviceenumerator-getdefaultaudioendpoint)
rechecks both roles independently. A real success requires the same active VB-CABLE render endpoint for both
Core Audio default roles, then a fresh stock WOW64 DirectSound probe passing
device creation, cooperative level, primary 3D buffer, format, caps and listener.
Only positive HRESULTs are not enough; the test requires S_OK at all six gates.
The probe emits no device identifier, game code, or audio samples. Only after
a green endpoint and DirectSound receipt should the Hy runner use this path.
