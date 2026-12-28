#!/bin/bash
# Generate the standard test audio into Assets/test_audio_files/ (gitignored).
# Existing files are kept unless --force. Stock-Mac tools only (python3, perl,
# afconvert, swift), except the MP3s, which need lame or ffmpeg and are skipped
# without one.
#
# Usage: generate-test-audio.sh [--force]
#        generate-test-audio.sh --render-tests <dir>       (make test-audio)
#        generate-test-audio.sh --blackhole-drivers [dir]  (make build-test-blackhole)
#
#   tone-short-1.wav / -2 / -3   8s stereo WAVs at distinct pitches — playlist,
#                                multi-file, and Close All tests
#   tone-long.wav                120s WAV — seek and skip-forward/back tests
#                                (skips reach ±60s)
#   rates/tone-<rate>-<bits>.wav tone-long at 44.1k/16, 48k/16, 88.2k/24 and
#                                96k/24 (plus a 96k/24 FLAC) — bit-perfect
#                                loopback checks
#   tone.flac                    8s FLAC — codec-label / format coverage
#   bpm-85.wav ... bpm-174.wav   30s kick+hat drum loops at exact BPMs (85,
#                                120, 128, 140, 174) — BPM-analyzer tests
#                                (scan-bpm.sh prints the detected bpm; compare
#                                against the filename)
#   key-am.wav / key-c.wav /     24s chord-progression loops in the named key
#   key-fsm.wav / key-eb.wav     (Am, C, F#m, Eb) — key-analyzer tests
#                                (scan-key.sh prints the detected key; the
#                                bpm-*.wav loops double as the atonal
#                                negative case, expecting no key)
#   tone-art-red.m4a             180s AAC tagged with title/artist and a solid
#   tone-art-blue.m4a            red/blue cover — art, header-tint, and
#                                dock-icon tests; play one after the other to
#                                exercise the art crossfade and tint animation.
#                                Minutes long so scrubbing is testable (iOS)
#   tone-cbr.mp3                 8s 192kbps CBR — the plain MP3 case
#   tone-vbr.mp3                 120s VBR (Xing/LAME header) — duration and
#                                seek accuracy, where a CBR file proves nothing
#                                because a bitrate guess happens to be right
#   tone-art-green.mp3           8s CBR tagged ID3v2 with title/artist and a
#                                green cover — the ID3 path, which shares no
#                                parser with the MP4 art above
set -euo pipefail

# Publish only complete encodes. Failed runs remove their partial output.
# TRAP: Vorbis encoding can stall on an empty input window. The alarm survives exec.
FFMPEG_LIMIT=60
ffmpeg_out() {
    local out="$1" partial status=0
    shift
    partial="$(dirname "$out")/.partial.$(basename "$out")"
    perl -e 'alarm shift; exec @ARGV or die "$ARGV[0]: $!\n"' "$FFMPEG_LIMIT" \
        ffmpeg -nostdin -loglevel error -y "$@" "$partial" || status=$?
    if [ "$status" -eq 0 ]; then
        mv -f "$partial" "$out"
        return
    fi
    rm -f "$partial"
    if [ "$status" -eq 142 ]; then
        echo "error: ffmpeg did not finish $out in ${FFMPEG_LIMIT}s and was killed" >&2
    else
        echo "error: ffmpeg failed (exit $status) making $out" >&2
    fi
    return "$status"
}

# BlackHole loopback drivers patched with test fault controls, built under
# build/ (default build/blackhole-drivers) into an installer package; never
# vendored or shipped.
if [ "${1:-}" = "--blackhole-drivers" ]; then
    python3 - "${2:-build/blackhole-drivers}" <<'DRIVER_PY'
import pathlib, plistlib, re, subprocess, sys, uuid

root = pathlib.Path(sys.argv[1]).resolve()
root.mkdir(parents=True, exist_ok=True)
revision = 'ffcb74433fbcf8c8ca5c736677c1a4864384dc09'
source = root/'upstream'
def run(*args):
    subprocess.run(args, check=True)
if not source.exists():
    run('git', 'clone', '--no-checkout', 'https://github.com/ExistentialAudio/BlackHole.git', str(source))
run('git', '-C', str(source), 'fetch', '--depth=1', 'origin', revision)
original = subprocess.check_output(['git', '-C', str(source), 'show', revision+':BlackHole/BlackHole.c'], text=True)
license_text = subprocess.check_output(['git', '-C', str(source), 'show', revision+':LICENSE'], text=True)

# Public AudioServerPlugIn custom properties: a leased fault mask and a hit
# counter. Expiry limits damage if the verifier itself is killed before cleanup.
state = r'''
#include <stdatomic.h>
#include <time.h>
static _Atomic(unsigned) gVibeTestFault = 0, gVibeTestHits = 0;
static _Atomic(time_t) gVibeTestExpiry = 0;
static unsigned VibeTestFault(void) {
    return time(NULL) < atomic_load(&gVibeTestExpiry) ? atomic_load(&gVibeTestFault) : 0;
}
'''
custom = "(inObjectID == kObjectID_Device || inObjectID == kObjectID_Box) && inAddress && (inAddress->mSelector == 'vbtf' || inAddress->mSelector == 'vbth')"
info = "(inObjectID == kObjectID_Device || inObjectID == kObjectID_Box) && inAddress && inAddress->mSelector == kAudioObjectPropertyCustomPropertyInfoList"
hooks = {
'HasProperty': f'if ({custom} || ({info})) return true;',
'IsPropertySettable': f'if ({custom}) {{ *outIsSettable = inAddress->mSelector == \'vbtf\'; return noErr; }}\n'
                     f'if ({info}) {{ *outIsSettable = false; return noErr; }}',
'GetPropertyDataSize': f'if ({custom}) {{ *outDataSize = sizeof(CFNumberRef); return noErr; }}\n'
                      f'if ({info}) {{ *outDataSize = 2 * sizeof(AudioServerPlugInCustomPropertyInfo); return noErr; }}',
'GetPropertyData': f'''
    if ({custom}) {{
        if (inDataSize < sizeof(CFNumberRef)) return kAudioHardwareBadPropertySizeError;
        SInt32 value = inAddress->mSelector == 'vbtf' ? VibeTestFault() : atomic_load(&gVibeTestHits);
        *(CFNumberRef*)outData = CFNumberCreate(NULL, kCFNumberSInt32Type, &value);
        *outDataSize = sizeof(CFNumberRef); return noErr;
    }}
    if ({info}) {{
        AudioServerPlugInCustomPropertyInfo entries[] = {{
            {{'vbtf', kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone}},
            {{'vbth', kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone}}
        }};
        if (inDataSize < sizeof(entries)) return kAudioHardwareBadPropertySizeError;
        memcpy(outData, entries, sizeof(entries)); *outDataSize = sizeof(entries); return noErr;
    }}
    unsigned fault = VibeTestFault();
    if (inAddress && inObjectID == kObjectID_Volume_Output_Master
            && inAddress->mSelector == kAudioLevelControlPropertyScalarValue && (fault & 7)) {{
        atomic_fetch_add(&gVibeTestHits, 1);
        if (fault & 1) return kAudioHardwareUnspecifiedError;
        if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
        *(Float32*)outData = NAN; *outDataSize = fault & 4 ? 0 : sizeof(Float32); return noErr;
    }}
    if (inAddress && ((inObjectID == kObjectID_Stream_Output
            && inAddress->mSelector == kAudioStreamPropertyPhysicalFormat && (fault & 8))
            || (inObjectID == kObjectID_Device
            && inAddress->mSelector == kAudioDevicePropertyNominalSampleRate && (fault & 64)))) {{
        atomic_fetch_add(&gVibeTestHits, 1); return kAudioHardwareUnspecifiedError;
    }}
    if (inAddress && inObjectID == kObjectID_Device
            && inAddress->mSelector == kAudioDevicePropertyDeviceIsAlive && (fault & 128)) {{
        if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
        atomic_fetch_add(&gVibeTestHits, 1);
        *(UInt32*)outData = 0; *outDataSize = sizeof(UInt32); return noErr;
    }}
''',
'SetPropertyData': f'''
    if ({custom}) {{
        if (inAddress->mSelector != 'vbtf' || inDataSize != sizeof(CFNumberRef) || !inData)
            return kAudioHardwareBadPropertySizeError;
        CFNumberRef number = *(CFNumberRef const*)inData;
        SInt32 mask = 0;
        if (!number || CFGetTypeID(number) != CFNumberGetTypeID()
                || !CFNumberGetValue(number, kCFNumberSInt32Type, &mask) || mask < 0 || mask > 255)
            return kAudioHardwareIllegalOperationError;
        atomic_store(&gVibeTestHits, 0);
        atomic_store(&gVibeTestExpiry, time(NULL) + 60);
        atomic_store(&gVibeTestFault, mask);
        AudioObjectPropertyAddress address = {{kAudioLevelControlPropertyScalarValue, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain}};
        gPlugIn_Host->PropertiesChanged(gPlugIn_Host, kObjectID_Volume_Output_Master, 1, &address);
        address.mSelector = kAudioStreamPropertyPhysicalFormat;
        gPlugIn_Host->PropertiesChanged(gPlugIn_Host, kObjectID_Stream_Output, 1, &address);
        AudioObjectPropertyAddress deviceAddresses[] = {{
            {{kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain}},
            {{kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain}}
        }};
        gPlugIn_Host->PropertiesChanged(gPlugIn_Host, kObjectID_Device, 2, deviceAddresses);
        return noErr;
    }}
    if (inAddress && inObjectID == kObjectID_Stream_Output
            && inAddress->mSelector == kAudioStreamPropertyPhysicalFormat && (VibeTestFault() & 48)) {{
        atomic_fetch_add(&gVibeTestHits, 1);
        return VibeTestFault() & 16 ? kAudioHardwareUnspecifiedError : noErr;
    }}
'''
}
staging = root/'package-root'/'Library'/'Audio'/'Plug-Ins'/'HAL'
for name, channels, bare, limited in [('VibeBlackHole', 16, False, False),
                                     ('VibeBlackHoleBare', 16, True, False),
                                     ('VibeBlackHole48', 2, False, True)]:
    bundle_id = 'com.commonwealthrecordings.vibe.test.'+name.lower()
    product = name+str(channels)+'ch'
    code = original
    if name == 'VibeBlackHole':
        code = state + code
        for method, hook in hooks.items():
            pattern = r'(static (?:Boolean|OSStatus)\s+BlackHole_'+method+r'\([^;]+?\)\s*\{)'
            code, count = re.subn(pattern, lambda m: m[0]+'\n'+hook+'\n', code, count=1)
            assert count == 1, method
    if bare:
        code, count = re.subn(r'^.*\{ kObjectID_(?:Volume|Mute)_[^\n]+\n', '', code, flags=re.M)
        assert count == 8, count
    definitions = f'#define kDriver_Name "{name}"\n#define kPlugIn_BundleID "{bundle_id}"\n#define kNumber_Of_Channels {channels}\n'
    definitions += '#define kCanBeDefaultDevice false\n#define kCanBeDefaultSystemDevice false\n'
    if bare: definitions += '#define kEnableVolumeControl false\n'
    if limited: definitions += '#define kSampleRates 48000\n'
    c_file = root/(product+'.c')
    c_file.write_text(definitions+code)
    check = r'''
#include <assert.h>
int main(void) {
    for (unsigned i = 0; i < kDevice_ObjectListSize; ++i) {
        if (kEnableVolumeControl) break;
        assert(kDevice_ObjectList[i].id != kObjectID_Volume_Input_Master);
        assert(kDevice_ObjectList[i].id != kObjectID_Volume_Output_Master);
        assert(kDevice_ObjectList[i].id != kObjectID_Mute_Input_Master);
        assert(kDevice_ObjectList[i].id != kObjectID_Mute_Output_Master);
    }
    return 0;
}
'''
    if name == 'VibeBlackHole':
        check = r'''
#include <assert.h>
static OSStatus VibeTestNotify(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a) { return noErr; }
int main(void) {
    AudioServerPlugInHostInterface host = {.PropertiesChanged = VibeTestNotify};
    gPlugIn_Host = &host;
    AudioObjectPropertyAddress address = {'vbtf', kAudioObjectPropertyScopeGlobal, 0};
    for (SInt32 mask = 1; mask <= 128; mask *= 2) {
        address.mSelector = 'vbtf';
        CFNumberRef number = CFNumberCreate(NULL, kCFNumberSInt32Type, &mask);
        assert(BlackHole_SetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Box, 0, &address, 0, NULL, sizeof(number), &number) == noErr);
        CFRelease(number);
        UInt32 size = 0; CFNumberRef readback = NULL; SInt32 readMask = 0;
        assert(BlackHole_GetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Box, 0, &address, 0, NULL, sizeof(readback), &size, &readback) == noErr);
        assert(CFNumberGetValue(readback, kCFNumberSInt32Type, &readMask) && readMask == mask); CFRelease(readback);
        AudioStreamBasicDescription data = {0};
        AudioObjectID object = kObjectID_Stream_Output;
        address.mSelector = kAudioStreamPropertyPhysicalFormat;
        if (mask < 8) { object = kObjectID_Volume_Output_Master; address.mSelector = kAudioLevelControlPropertyScalarValue; }
        if (mask >= 64) { object = kObjectID_Device; address.mSelector = mask == 64 ? kAudioDevicePropertyNominalSampleRate : kAudioDevicePropertyDeviceIsAlive; }
        OSStatus status = (mask == 16 || mask == 32)
            ? BlackHole_SetPropertyData(gAudioServerPlugInDriverRef, object, 0, &address, 0, NULL, sizeof(data), &data)
            : BlackHole_GetPropertyData(gAudioServerPlugInDriverRef, object, 0, &address, 0, NULL, sizeof(data), &size, &data);
        assert(atomic_load(&gVibeTestHits) == 1);
        assert(status == ((mask == 1 || mask == 8 || mask == 16 || mask == 64) ? kAudioHardwareUnspecifiedError : noErr));
        if (mask == 2) assert(isnan(*(Float32*)&data) && size == sizeof(Float32));
        if (mask == 4) assert(size == 0);
        if (mask == 128) assert(*(UInt32*)&data == 0);
        assert(gDevice_SampleRate == 48000);
    }
    atomic_store(&gVibeTestExpiry, time(NULL)-1); assert(VibeTestFault() == 0);
    return 0;
}
'''
    test_file = root/(product+'-check.c')
    test_file.write_text(definitions+code+check)
    test_binary = root/(product+'-check')
    run('xcrun', 'clang', '-fblocks', '-std=gnu11', '-O0', '-framework', 'CoreAudio', '-framework', 'CoreFoundation',
        '-framework', 'Accelerate', str(test_file), '-o', str(test_binary))
    run(str(test_binary))
    bundle = staging/(product+'.driver')
    (bundle/'Contents'/'MacOS').mkdir(parents=True, exist_ok=True)
    (bundle/'Contents'/'Resources').mkdir(exist_ok=True)
    (bundle/'Contents'/'Resources'/'LICENSE').write_text(license_text)
    factory = str(uuid.uuid5(uuid.NAMESPACE_DNS, bundle_id))
    with (bundle/'Contents'/'Info.plist').open('wb') as f:
        plistlib.dump({'CFBundleExecutable': product, 'CFBundleIdentifier': bundle_id,
                      'CFBundleName': product, 'CFBundlePackageType': 'BNDL', 'CFBundleVersion': '1',
                      'CFBundleShortVersionString': '0.7.1',
                      'CFPlugInFactories': {factory: 'BlackHole_Create'},
                      'CFPlugInTypes': {'443ABAB8-E7B3-491A-B985-BEB9187030DB': [factory]},
                      'VibeBlackHoleRevision': revision}, f)
    run('xcrun', 'clang', '-bundle', '-fblocks', '-std=gnu11', '-O2', '-arch', 'arm64', '-arch', 'x86_64',
        '-mmacosx-version-min=13.0', '-framework', 'CoreAudio', '-framework', 'CoreFoundation',
        '-framework', 'Accelerate', str(c_file), '-o', str(bundle/'Contents'/'MacOS'/product))
    run('codesign', '--force', '--sign', '-', str(bundle))
run('pkgbuild', '--root', str(root/'package-root'), '--identifier', 'com.commonwealthrecordings.vibe.test.blackhole',
    '--version', '1', '--ownership', 'recommended', str(root/'VibeBlackHoleTests.pkg'))
print('Built', root/'VibeBlackHoleTests.pkg')
print('Install this package with macOS Installer, then restart CoreAudio or reboot before testing.')
DRIVER_PY
    exit 0
fi

# Analytic fixtures for the render suite and the bit-perfect verifier. Only
# the MP3/MP2/QTA/Ogg fixtures and the FLACs Apple cannot encode need
# ffmpeg; without it XCTest skips them rather than passing them.
if [ "${1:-}" = "--render-tests" ]; then
    render_dir="${2:?usage: --render-tests <output-directory>}"
    mkdir -p "$render_dir"
    # The ISO/IEC 11172-4 Layer III compliance stream and its reference decode
    # (float32), from FFmpeg's FATE mirror. They are ISO's, so they are fetched
    # rather than committed, pinned by hash, and skipped when unreachable.
    (
        if [ ! -s "$render_dir/iso-compl.f32" ] && command -v rsync >/dev/null; then
            fate=rsync://fate-suite.ffmpeg.org/fate-suite/mp3-conformance
            if rsync --contimeout=20 --timeout=60 -q "$fate/compl.bit" "$render_dir/iso-compl.mp3" \
                    && rsync --contimeout=20 --timeout=60 -q "$fate/compl.f32" "$render_dir/iso-compl.f32" \
                    && printf '%s  %s\n%s  %s\n' \
                        3b93f3675821a5af4826abcff7097fa2e42efcc46154e02c992995f7e31dbc8e "$render_dir/iso-compl.mp3" \
                        f17b6744a4c01ab08c56c2eea9857e203291183dd6a2626ee6971cc19dc75fe7 "$render_dir/iso-compl.f32" \
                        | shasum -a 256 -c --quiet; then
                :
            else
                rm -f "$render_dir/iso-compl.mp3" "$render_dir/iso-compl.f32"
                echo "note: the ISO compliance stream could not be fetched; its test will skip" >&2
            fi
        fi
    ) &
    iso_fetch=$!
    python3 - "$render_dir" <<'AUDIO_PY'
from pathlib import Path
import math, struct, sys, json, multiprocessing
out=Path(sys.argv[1])
# Every WAV is seeded on its own, so they are written side by side once all
# are listed: one after another, sample by sample, they took most of a minute
# on CI. Fork, not spawn: this script is stdin, which a spawned child cannot
# import.
pending=[]
def wav(name, *args, **kwargs):
    if not (out/name).exists(): pending.append((name, args, kwargs))
def write_pending(spec):
    write_wav(spec[0], *spec[1], **spec[2])
def write_wav(name, rate, bits, channels, kind='noise', seconds=2, floating=False, marker=False, leading=0):
    path=out/name
    state=0x12345678
    data=bytearray()
    for n in range(int(rate*seconds)):
        for c in range(channels):
            state=(1664525*state+1013904223)&0xffffffff
            if n < int(rate*leading): value=0
            elif kind in ['noise','integer32'] or (marker and n<rate//10):
                value=(state/2147483648-1)*0.25 if bits==64 else ((state>>8)/8388608-1)*0.25
            elif kind=='silence': value=0
            elif kind=='impulse': value=0.5 if n==int(rate*0.25) else 0
            elif kind=='limits':
                quantum=2**-(23 if floating else bits-1)
                value=((state>>8)/8388608-1)*0.25 if n<rate//10 else [0,1-quantum,-1,quantum,-quantum][(n+c)%5]
            elif kind=='sweep': value=0.25*math.sin(2*math.pi*(10*n/rate+(rate*0.45-10)*(n/rate)**2/(2*seconds)))
            else: value=0.25*math.sin(2*math.pi*float(kind)*(c+1)*n/rate)
            if floating: data.extend(struct.pack('<d' if bits==64 else '<f',value))
            else:
                sample=(state>>2)-(1<<29) if kind=='integer32' else round(value*(1<<(bits-1)))
                sample=max(-(1<<(bits-1)), min((1<<(bits-1))-1,sample))
                data.extend(sample.to_bytes(bits//8,'little',signed=True))
    fmt=struct.pack('<HHIIHH',3 if floating else 1,channels,rate,rate*channels*(bits//8),channels*(bits//8),bits)
    path.write_bytes(b'RIFF'+struct.pack('<I',36+len(data))+b'WAVEfmt '+struct.pack('<I',16)+fmt+b'data'+struct.pack('<I',len(data))+data)
for rate in [44100,48000,88200,96000,176400,192000]:
    for bits in [16,24,32]:
        for channels in [1,2]:
            wav(f'noise-{rate}-{bits}-{channels}.wav',rate,bits,channels,floating=bits==32)
for channels in [4,8,16]:
    wav(f'noise-48000-24-{channels}.wav',48000,24,channels)
for kind in ['silence','impulse','limits','sweep','20','100','1000','8000','23000']:
    wav(f'{kind}.wav',48000,32,2,kind,seconds=8 if kind in ['silence','impulse'] else 4,floating=True)
for rate in [44100,48000,96000]:
    wav(f'tone-{rate}.wav',rate,32,2,'1000',seconds=4,floating=True)
for milliseconds in [300,700,1500]:
    wav(f'quiet-intro-{milliseconds}.wav',48000,32,2,'1000',seconds=4,floating=True,leading=milliseconds/1000)
for bits in [16,24]:
    wav(f'limits-{bits}.wav',48000,bits,2,'limits')
for kind in ['silence','impulse','sweep']:
    wav(f'marked-{kind}.wav',48000,32,2,kind,floating=True,marker=True)
# Keep nonzero low bits: scaling 24-bit noise into int32 cannot expose float32 loss.
wav('integer32-low-bits.wav',48000,32,2,'integer32')
wav('float64-low-bits.wav',48000,64,2,floating=True)
wav('integer32.wav',48000,32,2)
# The source of a FLAC at a rate past Apple's codec's limit.
wav('noise-705600-24-2.wav',705600,24,2,seconds=0.5)
with multiprocessing.get_context('fork').Pool() as pool:
    pool.map(write_pending, pending, chunksize=1)
# Bits written MSB first, then zero-padded to whole bytes.
class Bits:
    def __init__(self): self.parts = []
    def put(self, value, n):
        if n: self.parts.append(format(value & ((1 << n) - 1), f'0{n}b'))
    def __len__(self): return sum(map(len, self.parts))
    def bytes(self):
        s = ''.join(self.parts); s += '0' * (-len(s) % 8)
        return int(s, 2).to_bytes(len(s) // 8, 'big') if s else b''
# A seeded LCG's rand(n), below n, for the coded-directly streams.
def lcg(state):
    def rand(n):
        nonlocal state
        state = (1664525 * state + 1013904223) & 0xffffffff
        return (state >> 8) % n
    return rand
# Mixed blocks at 8 kHz (MPEG 2.5), which no encoder writes, so the spectrum is
# coded directly: big_values 0 and all 576 lines count1 values of -1, 0 or 1
# (count1 table B: four inverted value bits, a sign bit per nonzero value), so
# every decoder parses the same bits. Lines below 72, the block's long part,
# stay zero, since decoders transform that part differently at this rate; the
# scalefactors, subblock gains and a global gain that moves every granule
# exercise the band layout.
def mixed_8k(name, frames=40):
    path = out / name
    if path.exists(): return
    rand = lcg(0x12345678)
    stream = bytearray()
    for _ in range(frames):
        header, main = Bits(), Bits()
        for _ in range(33): main.put(rand(4), 2)  # scalefac_compress 202: 6 + 9 + 9 + 9 two-bit scalefactors
        for q in range(144):
            values = [0 if 4 * q + i < 72 or rand(5) < 3 else (1 if rand(2) else -1) for i in range(4)]
            main.put(15 - sum(8 >> i for i, v in enumerate(values) if v), 4)
            for v in values:
                if v: main.put(v < 0, 1)
        header.put(0x7ff, 11); header.put(0, 2); header.put(1, 2); header.put(1, 1)  # MPEG 2.5, Layer III, no CRC
        header.put(14, 4); header.put(2, 2); header.put(0, 1); header.put(0, 1)      # 160 kbps, 8 kHz, no padding, private
        header.put(3, 2); header.put(0, 2); header.put(0, 1); header.put(1, 1); header.put(0, 2)  # mono
        header.put(0, 8); header.put(0, 1)                             # main_data_begin, private bits
        header.put(len(main), 12); header.put(0, 9); header.put(166 + rand(25), 8); header.put(202, 9)
        header.put(1, 1); header.put(2, 2); header.put(1, 1)                  # window switching, short blocks, mixed
        header.put(0, 10)                                        # table_select, unused with big_values 0
        for _ in range(3): header.put(rand(8), 3)                # subblock gains
        header.put(rand(2), 1); header.put(1, 1)                        # scalefac_scale, count1 table B
        header.parts += main.parts
        stream += header.bytes().ljust(72 * 160000 // 8000, b'\0')
    path.write_bytes(stream)
mixed_8k('mixed-8k.mp3')
# Mixed blocks in intensity stereo at 48 kHz (MPEG-1), which no encoder writes, coded as mixed_8k codes its
# spectrum. In a mixed block each short window has its own intensity bound, and the long part is coded in
# intensity stereo only when every window is zero above it. So the right channel's lines stop at a band of
# each window's own, or in its long part, or nowhere. Its scalefactors are intensity positions 0 to 6. A
# window never stops at band 11, whose band 12 decoders position differently.
def mixed_is(name, frames=40):
    path = out / name
    if path.exists(): return
    rand = lcg(0x2468ace1)
    long_widths = [4, 4, 4, 4, 4, 4, 6, 6]                # long bands 0 to 7
    short_widths = [4, 6, 6, 10, 12, 14, 16, 20, 26, 66]  # short bands 3 to 12
    stream = bytearray()
    for _ in range(frames):
        header, main, side = Bits(), Bits(), []
        for _ in range(2):
            for ch in range(2):
                start = len(main)
                for _ in range(35): main.put(rand(7) if ch else rand(8), 3)  # long bands 0 to 7, short 3 to 11
                if ch == 0:
                    lines = [rand(5) < 2 for _ in range(576)]
                else:
                    lines, at = [False] * 576, 0
                    tops, long_top = [rand(9) + 2 for _ in range(3)], [-1, 3, 7][rand(3)]  # a top of 2 is none
                    for band, width in enumerate(long_widths):
                        for i in range(width): lines[at + i] = band <= long_top and rand(3) == 0
                        at += width
                    for band, width in enumerate(short_widths, start=3):
                        for window in range(3):
                            for i in range(width): lines[at + i] = band <= tops[window] and rand(3) == 0
                            at += width
                for q in range(144):
                    values = [(1 if rand(2) else -1) if lines[4 * q + i] else 0 for i in range(4)]
                    main.put(15 - sum(8 >> i for i, v in enumerate(values) if v), 4)
                    for v in values:
                        if v: main.put(v < 0, 1)
                side.append((len(main) - start, 170 + rand(25), [rand(4) for _ in range(3)], rand(2)))
        header.put(0x7ff, 11); header.put(3, 2); header.put(1, 2); header.put(1, 1)  # MPEG-1, Layer III, no CRC
        header.put(14, 4); header.put(1, 2); header.put(0, 1); header.put(0, 1)      # 320 kbps, 48 kHz, no padding, private
        header.put(1, 2); header.put(1, 2); header.put(0, 1); header.put(1, 1); header.put(0, 2)  # joint stereo, intensity stereo only
        header.put(0, 9); header.put(0, 3); header.put(0, 8)                  # main_data_begin, private bits, scfsi
        for length, gain, subblock, scale in side:
            header.put(length, 12); header.put(0, 9); header.put(gain, 8); header.put(13, 4)  # scalefac_compress 13: three bits each
            header.put(1, 1); header.put(2, 2); header.put(1, 1)              # window switching, short blocks, mixed
            header.put(0, 10)                                    # table_select, unused with big_values 0
            for g in subblock: header.put(g, 3)
            header.put(0, 1); header.put(scale, 1); header.put(1, 1)           # preflag, scalefac_scale, count1 table B
        header.parts += main.parts
        stream += header.bytes().ljust(144 * 320000 // 48000, b'\0')
    path.write_bytes(stream)
mixed_is('mixed-is.mp3')
# Legal FLACs no encoder here writes, coded directly (testDrFLACDecodesWhatTheFileHolds and
# testDrFLACSeeksFurtherThanThirtyTwoBitsOfFrames): Rice partition orders past the streamable subset's
# 8, which RFC 9639 section 9.2.7 allows up to 15, in a 24-bit stream and in a 32-bit one's 33-bit side
# channel; and a stream longer than 2^32 frames, each FLAC frame a constant of its own.
def crc_table(poly, width):
    top, mask, table = 1 << (width - 1), (1 << width) - 1, []
    for byte in range(256):
        c = byte << (width - 8)
        for _ in range(8): c = ((c << 1) ^ poly) & mask if c & top else (c << 1) & mask
        table.append(c)
    return table
CRC8, CRC16 = crc_table(0x07, 8), crc_table(0x8005, 16)
def crc8(data):
    c = 0
    for b in data: c = CRC8[c ^ b]
    return c
def crc16(data):
    c = 0
    for b in data: c = ((c << 8) & 0xffff) ^ CRC16[(c >> 8) ^ b]
    return c
def utf8_number(n):
    if n < 0x80: return bytes([n])
    length = 2 if n < 0x800 else 3 if n < 0x10000 else 4
    tail = [0x80 | (n >> (6 * i)) & 0x3f for i in range(length - 1)][::-1]
    return bytes([(0xff00 >> length) & 0xff | n >> (6 * (length - 1))] + tail)
# A FIXED subframe whose residual is RICE2-coded in 2^partition_order partitions, one of them escaped to raw.
def fixed_subframe(bits, samples, width, order, partition_order, escaped):
    bits.put((0b001000 | order) << 1, 8)
    for s in samples[:order]: bits.put(s, width)
    residuals = [samples[n] - samples[n - 1] if order else samples[n] for n in range(order, len(samples))]
    bits.put(1, 2); bits.put(partition_order, 4)
    start = 0
    for p in range(1 << partition_order):
        part = residuals[start:start + (len(samples) >> partition_order) - (order if p == 0 else 0)]
        start += len(part)
        if p == escaped:
            raw = max([(r if r >= 0 else ~r).bit_length() + 1 for r in part], default=1)
            bits.put(31, 5); bits.put(raw, 5)
            for r in part: bits.put(r, raw)
            continue
        zigzag = [2 * r if r >= 0 else -2 * r - 1 for r in part]
        k = min(30, max(0, (sum(zigzag) // max(len(zigzag), 1)).bit_length() - 1))
        bits.put(k, 5)
        for u in zigzag:
            bits.parts.append('0' * (u >> k) + '1'); bits.put(u, k)
def flac_frame(number, block, rate_code, channel_code, size_code, body):
    head = bytes([0xff, 0xf8, 0x70 | rate_code, channel_code << 4 | size_code << 1]) + utf8_number(number) + (block - 1).to_bytes(2, 'big')
    frame = head + bytes([crc8(head)]) + body.bytes()
    return frame + crc16(frame).to_bytes(2, 'big')
def write_flac(path, rate, bps, channels, block, total, frames):
    info = Bits()
    for value, n in [(block, 16), (block, 16), (0, 24), (0, 24), (rate, 20), (channels - 1, 3), (bps - 1, 5), (total, 36), (0, 128)]:
        info.put(value, n)
    path.write_bytes(b'fLaC' + bytes([0x80, 0, 0, 34]) + info.bytes() + b''.join(frames))
def wav_channels(name):
    data = (out / name).read_bytes()
    channels, width = struct.unpack_from('<H', data, 22)[0], struct.unpack_from('<H', data, 34)[0] // 8
    values = [int.from_bytes(data[i:i + width], 'little', signed=True) for i in range(44, len(data), width)]
    return [values[c::channels] for c in range(channels)]
def partition_orders(name, source, side):
    path = out / name
    if path.exists(): return
    left, right = wav_channels(source)
    channels = [left, [l - r for l, r in zip(left, right)]] if side else [left, right]
    total, frames = len(left), []
    for number, start in enumerate(range(0, total, 4096)):
        n, body = min(4096, total - start), Bits()
        order = min(9 if side else 9 + number % 4, (n & -n).bit_length() - 1)  # as far as the block divides
        for c, samples in enumerate(channels):
            width = 24 if not side else 32 + c
            fixed_subframe(body, samples[start:start + n], width, 0 if side else 1, order, number % 3)
        frames.append(flac_frame(number, n, 0b1010, 0b1000 if side else 0b0001, 0b111 if side else 0b110, body))
    write_flac(path, 48000, 32 if side else 24, 2, 4096, total, frames)
partition_orders('flac-partition-orders.flac', 'noise-48000-24-2.wav', side=False)
partition_orders('flac-32-partition-order.flac', 'integer32-low-bits.wav', side=True)
def long_constant(name, frames=65538, block=65535):
    path = out / name
    if path.exists(): return
    stream = []
    for number in range(frames):
        body = Bits(); body.put(0, 8); body.put(((number * 7919) & 0xffff) - 32768, 16)  # CONSTANT subframe
        stream.append(flac_frame(number, block, 0b0011, 0b0000, 0b100, body))
    write_flac(path, 192000, 16, 1, block, frames * block, stream)
long_constant('flac-long.flac')
(out/'manifest.json').write_text(json.dumps({'seed':'0x12345678','rates':[44100,48000,88200,96000,176400,192000],'duration':2,'noisePeak':0.25},indent=2))
AUDIO_PY
    render_source="$render_dir/noise-48000-24-2.wav"
    [ -s "$render_dir/lossless.flac" ] || afconvert -f flac -d flac "$render_source" "$render_dir/lossless.flac"
    [ -s "$render_dir/lossless-8ch.flac" ] || afconvert -f flac -d flac "$render_dir/noise-48000-24-8.wav" "$render_dir/lossless-8ch.flac"
    [ -s "$render_dir/lossless.m4a" ] || afconvert -f m4af -d alac "$render_source" "$render_dir/lossless.m4a"
    [ -s "$render_dir/lossless.aiff" ] || afconvert -f AIFF -d BEI24 "$render_source" "$render_dir/lossless.aiff"
    # Every coding afconvert writes into a WAV or an AIFF(-C), which dr_wav decodes as Apple does
    # (testDrWAVDecodesAsAppleDoes): AIFF-C's twos, in24 and in32 are what Apple's tools write for 16, 24 and 32 bits.
    for coding in UI8 ulaw alaw; do
        [ -s "$render_dir/wav-$coding.wav" ] || afconvert -f WAVE -d "$coding" "$render_source" "$render_dir/wav-$coding.wav"
    done
    [ -s "$render_dir/aiff-BEI8.aif" ] || afconvert -f AIFF -d BEI8 "$render_source" "$render_dir/aiff-BEI8.aif"
    for coding in BEI8 BEI16 BEI24 BEI32 BEF32 BEF64 UI8 ulaw alaw ima4; do
        [ -s "$render_dir/aifc-$coding.aif" ] || afconvert -f AIFC -d "$coding" "$render_source" "$render_dir/aifc-$coding.aif"
    done
    [ -s "$render_dir/aifc-ima4-mono.aif" ] || afconvert -f AIFC -d ima4 -c 1 "$render_source" "$render_dir/aifc-ima4-mono.aif"
    [ -s "$render_dir/wave64-LEI24.w64" ] || afconvert -f W64f -d LEI24 "$render_source" "$render_dir/wave64-LEI24.w64"
    [ -s "$render_dir/rf64-LEI24.wav" ] || afconvert -f RF64 -d LEI24 "$render_source" "$render_dir/rf64-LEI24.wav"
    [ -s "$render_dir/lossy.m4a" ] || afconvert -f m4af -d aac -b 192000 "$render_source" "$render_dir/lossy.m4a"
    [ -s "$render_dir/lossless.caf" ] || afconvert -f caff -d alac "$render_source" "$render_dir/lossless.caf"
    for ext in aif wave bwf; do
        if [ "$ext" = aif ]; then render_copy="$render_dir/lossless.aiff"; else render_copy="$render_source"; fi
        [ -s "$render_dir/alias.$ext" ] || cp "$render_copy" "$render_dir/alias.$ext"
    done
    for ext in mp4 m4b m4r; do
        [ -s "$render_dir/alias.$ext" ] || cp "$render_dir/lossy.m4a" "$render_dir/alias.$ext"
    done
    [ -s "$render_dir/lossy.aac" ] || afconvert -f adts -d aac -b 192000 "$render_source" "$render_dir/lossy.aac"
    [ -s "$render_dir/alias.adts" ] || cp "$render_dir/lossy.aac" "$render_dir/alias.adts"
    if command -v ffmpeg >/dev/null; then
        # encode <name> <source> <ffmpeg output options...>: made once, into the render directory.
        encode() { local name="$1" source="$2"; shift 2; [ -s "$render_dir/$name" ] || ffmpeg_out "$render_dir/$name" -i "$source" "$@"; }
        encode cbr.mp3 "$render_source" -c:a libmp3lame -b:a 192k
        encode vbr.mp3 "$render_source" -c:a libmp3lame -q:a 2
        # No Xing or Info frame: CoreAudio counts the packets by reading every frame, which a stream must not wait for.
        encode cbr-noinfo.mp3 "$render_source" -c:a libmp3lame -b:a 192k -write_xing 0
        encode vbr-noxing.mp3 "$render_source" -c:a libmp3lame -q:a 2 -write_xing 0
        encode lossy.mp2 "$render_source" -c:a mp2 -b:a 192k
        # MPEG in a WAV: fixed-size packets with no descriptions. CoreAudio opens one only when every frame is one size, which 48 kHz CBR is.
        encode mp3-in.wav "$render_dir/cbr.mp3" -c:a copy -f wav
        encode mp2-in.wav "$render_dir/lossy.mp2" -c:a copy -f wav
        # A master limited to full scale, whose decode overshoots it: the overs a float decode keeps and Apple's clips.
        encode hot.mp3 "$render_source" -af volume=12dB,alimiter=limit=1:level=false -c:a libmp3lame -b:a 320k
        # Mono Layer III, whose private bits are five where stereo's are three.
        encode mono.mp3 "$render_source" -ac 1 -c:a libmp3lame -b:a 128k
        # Mono with no Info frame: a stream that changes from mono to stereo starts with it.
        encode mono-noinfo.mp3 "$render_source" -ac 1 -c:a libmp3lame -b:a 128k -write_xing 0
        # MPEG-2 at 8 kbps: frames of a few bytes of payload, whose reservoir reaches back past MPEG-1's seek preroll.
        encode lsf-8k.mp3 "$render_source" -ar 24000 -c:a libmp3lame -b:a 8k
        # TRAP: FFmpeg 9.1 states an MPEG-2 file's priming 529 frames short in the LAME tag. LAME's priming is
        # always 576. So the tag is set to 576, and its CRC rewritten, or the file plays 529 frames long.
        [ -s "$render_dir/lsf-8k.mp3" ] && python3 - "$render_dir/lsf-8k.mp3" <<'PY'
import sys
path = sys.argv[1]
data = bytearray(open(path, 'rb').read())
start = 10 + (data[6] << 21 | data[7] << 14 | data[8] << 7 | data[9]) if data[:3] == b'ID3' else 0
info = data.find(b'Info', start, start + 64)
lame = data.find(b'Lavc', info, info + 160)
if info < 0 or lame < 0:
    sys.exit(f'error: no LAME tag in {path}')
data[lame + 21] = 576 >> 4
data[lame + 22] = (576 & 0xF) << 4 | (data[lame + 22] & 0xF)
# The tag's CRC covers the frame's first 190 bytes, with the CRC itself read as zero.
data[lame + 34:lame + 36] = b'\0\0'
crc = 0
for byte in data[start:start + 190]:
    crc ^= byte
    for _ in range(8):
        crc = crc >> 1 ^ 0xA001 if crc & 1 else crc >> 1
data[lame + 34:lame + 36] = crc.to_bytes(2, 'big')
open(path, 'wb').write(data)
PY
        # FFmpeg's float decode of the generated 8 kHz mixed-block stream: the reference testDrMP3DecodesMixedBlocksAt8kHzAsFFmpegDoes reads.
        [ -s "$render_dir/mixed-8k.f32" ] || ffmpeg_out "$render_dir/mixed-8k.f32" -c:a mp3float -i "$render_dir/mixed-8k.mp3" -f f32le
        # And of the intensity-stereo mixed-block stream, which testDrMP3BoundsIntensityStereoPerWindowInMixedBlocks reads.
        [ -s "$render_dir/mixed-is.f32" ] || ffmpeg_out "$render_dir/mixed-is.f32" -c:a mp3float -i "$render_dir/mixed-is.mp3" -f f32le
        encode lossy.qta "$render_source" -c:a aac -f mov
        # WAVE_FORMAT_EXTENSIBLE files with a channel mask, and FLACs at three to eight channels. dr_wav and dr_flac
        # must state their layouts as CoreAudio's parser does (testOwnDecodersStateWhatCoreAudioStates).
        for layout in 2.1 3.0 4.0 quad 5.0 5.1 '5.1(side)' 6.0 6.1 7.1 '7.1(wide)' FL+FR+TC; do
            name=$(printf '%s' "$layout" | tr -d '()+'); name=${name//./-}
            [ -s "$render_dir/mask-$name.wav" ] || ffmpeg_out "$render_dir/mask-$name.wav" -f lavfi -i anoisesrc=d=0.25:r=48000:a=0.1:seed=7 \
                -af "aformat=channel_layouts=$layout" -c:a pcm_s16le
        done
        for layout in 3-0 quad 5-0 5-1 6-1 7-1; do
            encode "channels-$layout.flac" "$render_dir/mask-$layout.wav" -c:a flac
        done
        # 5.1 in AIFF's CHAN chunk, in an order no WAVE mask names, as Apple's tools write it.
        [ -s "$render_dir/chan-5-1-b.aif" ] || afconvert -f AIFF -d BEI16 -l MPEG_5_1_B "$render_dir/mask-5-1.wav" "$render_dir/chan-5-1-b.aif"
        # The WAV ADPCMs, which afconvert cannot write.
        encode wav-ima-adpcm.wav "$render_source" -c:a adpcm_ima_wav
        encode wav-ms-adpcm.wav "$render_source" -c:a adpcm_ms
        # Ogg: CoreAudio reads it but its writer refuses every input. Vorbis is
        # ffmpeg's own encoder, since Homebrew's build has no libvorbis; Opus
        # is libopus, whose file declares the length it decodes to.
        encode lossy.ogg "$render_source" -c:a vorbis -strict -2
        [ -s "$render_dir/alias.oga" ] || { [ -s "$render_dir/lossy.ogg" ] && cp "$render_dir/lossy.ogg" "$render_dir/alias.oga"; }
        # The same packets in 100 ms pages, near oggenc's size, where FFmpeg's muxer writes one-second pages. A
        # streaming open reads the first audio page and the end, and in pages this size the two lie apart.
        # FFmpeg's Vorbis encoder is deterministic, so a second encode writes lossy.ogg's packets.
        # TRAP: a copy of lossy.ogg is not the same. FFmpeg 9.1's copy states the last page's granule 256 frames long.
        encode paged.ogg "$render_source" -c:a vorbis -strict -2 -page_duration 100000
        # 5.1 Vorbis with a tone in each channel, in Vorbis I's channel order. FFmpeg's own encoder is stereo only,
        # and Homebrew's ffmpeg has no libvorbis. So ffmpeg writes the 5.1 WAV and oggenc (vorbis-tools), which is
        # libvorbis, encodes it. The WAV is removed, or every WAV test would read it.
        if [ ! -s "$render_dir/surround.ogg" ]; then
            ffmpeg_out "$render_dir/.surround.wav" -f lavfi \
                -i 'aevalsrc=0.125*sin(2*PI*500*t)|0.125*sin(2*PI*700*t)|0.125*sin(2*PI*900*t)|0.125*sin(2*PI*60*t)|0.125*sin(2*PI*1300*t)|0.125*sin(2*PI*1700*t):c=5.1:s=48000:d=2' \
                -c:a pcm_s16le -fflags +bitexact
            oggenc --quiet -o "$render_dir/.partial.surround.ogg" "$render_dir/.surround.wav" \
                && mv -f "$render_dir/.partial.surround.ogg" "$render_dir/surround.ogg"
            rm -f "$render_dir/.surround.wav" "$render_dir/.partial.surround.ogg"
        fi
        encode lossy.opus "$render_source" -c:a libopus -b:a 128k
        # FLAC in Ogg, which dr_flac plays. CoreAudio's parser decodes its first page only, so the handle keeps it from it.
        encode ogg-flac.oga "$render_source" -c:a flac
        # Legal FLACs that Apple's codec refuses, or that dr_flac could not decode or seek before Vibe's fixes to it
        # (testDrFLACDecodesWhatTheFileHolds): every frame's first residual partition empty, block sizes of 16 and
        # 65535, 705.6 kHz, and 32-bit stereo in each side-channel mode.
        encode flac-zero-residual.flac "$render_source" -c:a flac -frame_size 4096 -lpc_type levinson -min_partition_order 8 -max_partition_order 8 -min_prediction_order 16 -max_prediction_order 16
        encode flac-block16.flac "$render_source" -c:a flac -frame_size 16
        encode flac-block65535.flac "$render_source" -c:a flac -frame_size 65535
        encode flac-705600.flac "$render_dir/noise-705600-24-2.wav" -c:a flac -frame_size 4096  # its default block size there is an illegal 65536
        for mode in mid_side left_side right_side; do
            encode "flac-32-$mode.flac" "$render_dir/integer32-low-bits.wav" -c:a flac -sample_fmt s32 -bits_per_raw_sample 32 -strict experimental -ch_mode "$mode"
        done
    fi
    # Fetched beside everything above, which never waits on the network.
    wait "$iso_fetch"
    exit 0
fi

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$REPO_ROOT/Assets/test_audio_files"
FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1
mkdir -p "$OUT"

have() { [ $FORCE -eq 0 ] && [ -s "$OUT/$1" ]; }

# Amplitude-modulated sine WAV: gen_wav <path> <freq_hz> <seconds>
gen_wav() {
    python3 - "$1" "$2" "$3" <<'PY'
import sys, wave, math, struct
path, freq, secs = sys.argv[1], float(sys.argv[2]), float(sys.argv[3])
rate = 44100
w = wave.open(path, 'w')
w.setnchannels(2); w.setsampwidth(2); w.setframerate(rate)
frames = bytearray()
for i in range(int(rate * secs)):
    # 2 Hz tremolo so the waveform view shows visible structure, not a bar.
    v = int(12000 * math.sin(2 * math.pi * freq * i / rate)
                  * (0.5 + 0.5 * math.sin(2 * math.pi * 2 * i / rate)))
    frames += struct.pack('<hh', v, v)
w.writeframes(bytes(frames)); w.close()
PY
}

have tone-short-1.wav || gen_wav "$OUT/tone-short-1.wav" 220 8
have tone-short-2.wav || gen_wav "$OUT/tone-short-2.wav" 330 8
have tone-short-3.wav || gen_wav "$OUT/tone-short-3.wav" 440 8
have tone-long.wav    || gen_wav "$OUT/tone-long.wav"    220 120

if ! have tone.flac; then
    afconvert -f flac -d flac "$OUT/tone-short-1.wav" "$OUT/tone.flac"
fi

# The rates and word lengths a DAC is asked for, so a loopback can prove each
# arrives unchanged (verify-bit-perfect.swift).
mkdir -p "$OUT/rates"
for spec in 44100-16 48000-16 88200-24 96000-24; do
    have "rates/tone-$spec.wav" \
        || afconvert -f WAVE -d "LEI${spec#*-}@${spec%-*}" "$OUT/tone-long.wav" "$OUT/rates/tone-$spec.wav"
done
have rates/tone-96000-24.flac || afconvert -f flac -d flac "$OUT/rates/tone-96000-24.wav" "$OUT/rates/tone-96000-24.flac"

# Kick/hat drum loop at an exact tempo: gen_bpm_wav <path> <bpm> <seconds>.
# Kick (40-120 Hz sweep) on every beat, hat (noise burst) on the offbeats —
# strong low-frequency onsets on the quarter grid so the analyzer's base
# tempo is unambiguous, offbeat hats so it also sees 8th-note flux.
gen_bpm_wav() {
    python3 - "$1" "$2" "$3" <<'PY'
import sys, wave, math, struct, random
path, bpm, secs = sys.argv[1], float(sys.argv[2]), float(sys.argv[3])
rate = 44100
n = int(rate * secs)
buf = [0.0] * n
beat = 60.0 / bpm
kick_len = int(0.12 * rate)
hat_len = int(0.03 * rate)
random.seed(1234)  # deterministic output — idempotent files
k = 0
while True:
    t = k * beat
    if t >= secs:
        break
    start = int(t * rate)
    phase = 0.0
    for i in range(min(kick_len, n - start)):
        tt = i / rate
        f = 40 + 80 * math.exp(-tt * 25)   # pitch sweep 120 -> 40 Hz
        phase += 2 * math.pi * f / rate
        buf[start + i] += 0.9 * math.exp(-tt * 28) * math.sin(phase)
    hs = int((t + beat / 2) * rate)
    for i in range(min(hat_len, max(0, n - hs))):
        tt = i / rate
        buf[hs + i] += 0.25 * math.exp(-tt * 120) * (random.random() * 2 - 1)
    k += 1
w = wave.open(path, 'w')
w.setnchannels(2); w.setsampwidth(2); w.setframerate(rate)
frames = bytearray()
for v in buf:
    s = int(max(-1.0, min(1.0, v)) * 26000)
    frames += struct.pack('<hh', s, s)
w.writeframes(bytes(frames)); w.close()
PY
}

for bpm in 85 120 128 140 174; do
    have "bpm-$bpm.wav" || gen_bpm_wav "$OUT/bpm-$bpm.wav" "$bpm" 30
done

# Chord-progression loop in a known key: gen_key_wav <path> <root_pc> <minor>
# <seconds>. root_pc is the tonic's pitch class (0=C .. 11=B). A i-iv-v-i
# (minor) or I-IV-V-I (major) progression of sustained triads with an octave
# bass, three sine partials per tone — strongly tonal, all inside the key's
# scale, tonic-heavy, so the key analyzer's verdict is unambiguous.
gen_key_wav() {
    python3 - "$1" "$2" "$3" "$4" <<'PY'
import sys, wave, math, struct
path, root_pc, minor, secs = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), float(sys.argv[4])
rate = 44100
n = int(rate * secs)
buf = [0.0] * n
third = 3 if minor else 4
# Chord roots relative to the tonic, all triads in the tonic's mode quality.
progression = [0, 5, 7, 0]
chord_secs = 2.0
root_midi = 48 + root_pc  # tonic around C3-B3
def add_tone(start, dur, midi, amp):
    f = 440.0 * 2 ** ((midi - 69) / 12.0)
    length = min(int(dur * rate), n - start)
    for h, ha in ((1, 1.0), (2, 0.35), (3, 0.15)):
        w = 2 * math.pi * f * h / rate
        for i in range(length):
            env = min(1.0, i / (0.01 * rate)) * math.exp(-i / rate / 1.5)
            buf[start + i] += amp * ha * env * math.sin(w * i)
k = 0
while k * chord_secs < secs:
    start = int(k * chord_secs * rate)
    degree = progression[k % len(progression)]
    chord_root = root_midi + degree
    add_tone(start, chord_secs, chord_root - 12, 0.9)   # bass octave
    add_tone(start, chord_secs, chord_root, 0.6)
    add_tone(start, chord_secs, chord_root + third, 0.5)
    add_tone(start, chord_secs, chord_root + 7, 0.5)
    k += 1
peak = max(abs(v) for v in buf) or 1.0
w = wave.open(path, 'w')
w.setnchannels(2); w.setsampwidth(2); w.setframerate(rate)
frames = bytearray()
for v in buf:
    s = int(v / peak * 26000)
    frames += struct.pack('<hh', s, s)
w.writeframes(bytes(frames)); w.close()
PY
}

have key-am.wav  || gen_key_wav "$OUT/key-am.wav"  9  1 24
have key-c.wav   || gen_key_wav "$OUT/key-c.wav"   0  0 24
have key-fsm.wav || gen_key_wav "$OUT/key-fsm.wav" 6  1 24
have key-eb.wav  || gen_key_wav "$OUT/key-eb.wav"  3  0 24

# Solid 300x300 PNG cover, written without any imaging deps:
#   gen_png <path> <r> <g> <b>
gen_png() {
    python3 - "$1" "$2" "$3" "$4" <<'PY'
import sys, zlib, struct
path = sys.argv[1]
r, g, b = (int(v) for v in sys.argv[2:5])
w = h = 300
def chunk(t, d):
    c = t + d
    return struct.pack('>I', len(d)) + c + struct.pack('>I', zlib.crc32(c))
raw = b''.join(b'\x00' + bytes([r, g, b] * w) for _ in range(h))
png = (b'\x89PNG\r\n\x1a\n'
       + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
       + chunk(b'IDAT', zlib.compress(raw))
       + chunk(b'IEND', b''))
open(path, 'wb').write(png)
PY
}

# Tagged AAC with a solid-color cover:
#   gen_art_m4a <output name> <source wav> <r> <g> <b> <title> <artist>
gen_art_m4a() {
    local name="$1" src="$2" r="$3" g="$4" b="$5" title="$6" artist="$7"
    gen_png "$OUT/.art.png" "$r" "$g" "$b"
    afconvert -f m4af -d aac "$src" "$OUT/.plain.m4a"
    # AVFoundation passthrough re-export to attach iTunes-style metadata
    # (title/artist/embedded art) that TagLib's MP4 parser reads.
    swift - "$OUT/.plain.m4a" "$OUT/.art.png" "$OUT/$name" "$title" "$artist" <<'SWIFT'
import AVFoundation
let args = CommandLine.arguments
let src = URL(fileURLWithPath: args[1])
let artData = try! Data(contentsOf: URL(fileURLWithPath: args[2]))
let dst = URL(fileURLWithPath: args[3])
try? FileManager.default.removeItem(at: dst)
let asset = AVURLAsset(url: src)
guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
    print("no export session"); exit(1)
}
func item(_ id: AVMetadataIdentifier, _ value: NSObject & NSCopying) -> AVMetadataItem {
    let m = AVMutableMetadataItem()
    m.identifier = id
    m.value = value
    return m
}
let art = AVMutableMetadataItem()
art.identifier = .iTunesMetadataCoverArt
art.dataType = kCMMetadataBaseDataType_PNG as String
art.value = artData as NSData
export.metadata = [art,
                   item(.iTunesMetadataSongName, args[4] as NSString),
                   item(.iTunesMetadataArtist, args[5] as NSString)]
export.outputURL = dst
export.outputFileType = .m4a
let sem = DispatchSemaphore(value: 0)
export.exportAsynchronously { sem.signal() }
sem.wait()
guard export.status == .completed else {
    print("export failed:", export.error?.localizedDescription ?? "unknown"); exit(1)
}
SWIFT
    rm -f "$OUT/.art.png" "$OUT/.plain.m4a"
}

# Minutes long so the art files can exercise scrubbing.
if ! have tone-art-red.m4a; then
    gen_wav "$OUT/.art-src-1.wav" 220 180
    gen_art_m4a tone-art-red.m4a  "$OUT/.art-src-1.wav" 200 40 60  "Red Art Test"  "Art Tester"
    rm -f "$OUT/.art-src-1.wav"
fi
if ! have tone-art-blue.m4a; then
    gen_wav "$OUT/.art-src-2.wav" 330 180
    gen_art_m4a tone-art-blue.m4a "$OUT/.art-src-2.wav" 40 90 220  "Blue Art Test" "Art Tester"
    rm -f "$OUT/.art-src-2.wav"
fi

# ---------------------------------------------------------------------------
# MP3: macOS ships an MP3 decoder and no encoder. `afconvert -hf` lists 'MPG3'
# as writable, but the encode fails with ExtAudioFileSetProperty ('cfmt')
# 'fmt?' — no afconvert flag fixes it. Use lame (preferred, smaller) or ffmpeg,
# and skip the files when neither is installed.
# ---------------------------------------------------------------------------
MP3ENC=""
command -v lame   >/dev/null 2>&1 && MP3ENC=lame
[ -z "$MP3ENC" ] && command -v ffmpeg >/dev/null 2>&1 && MP3ENC=ffmpeg

# gen_mp3 <dst> <src wav> <cbr|vbr>
gen_mp3() {
    case "$MP3ENC:$3" in
        lame:cbr)   lame --quiet -b 192 "$2" "$1" ;;
        lame:vbr)   lame --quiet -V 2   "$2" "$1" ;;
        ffmpeg:cbr) ffmpeg_out "$1" -i "$2" -codec:a libmp3lame -b:a 192k ;;
        ffmpeg:vbr) ffmpeg_out "$1" -i "$2" -codec:a libmp3lame -q:a 2    ;;
    esac
}

# Stamp the APIC picture type to 3 (Front cover); lame cannot and ffmpeg
# writes 0 (Other). Real files carry 3, and a fixture reaching
# getAlbumArtID3v2 only through its any-type fallback would hide a regression
# in the front-cover branch it prefers.
set_apic_front_cover() {
    python3 - "$1" <<'PY'
import sys
path = sys.argv[1]
d = bytearray(open(path, 'rb').read())
i = d.find(b'APIC')                 # ID3v2 precedes the audio, so this is the frame
if i < 0:
    sys.exit("no APIC frame in %s" % path)
j = d.index(b'\x00', i + 11)        # body: encoding(1), then null-terminated MIME
d[j + 1] = 3
open(path, 'wb').write(d)
PY
}

# ID3v2 title/artist/cover, which shares no parser with the MP4 art above:
#   gen_art_mp3 <dst> <src wav> <r> <g> <b> <title> <artist>
gen_art_mp3() {
    local dst="$1" src="$2" r="$3" g="$4" b="$5" title="$6" artist="$7"
    gen_png "$OUT/.art.png" "$r" "$g" "$b"
    case "$MP3ENC" in
        lame)
            lame --quiet -b 192 --id3v2-only \
                 --tt "$title" --ta "$artist" --ti "$OUT/.art.png" "$src" "$dst"
            ;;
        ffmpeg)
            # Without attached_pic the image is a video stream some parsers
            # read as a second track, not embedded art.
            ffmpeg_out "$dst" -i "$src" -i "$OUT/.art.png" \
                   -map 0:a -map 1:v -codec:a libmp3lame -b:a 192k -codec:v copy \
                   -id3v2_version 3 -disposition:v attached_pic \
                   -metadata title="$title" -metadata artist="$artist"
            ;;
    esac
    set_apic_front_cover "$dst"
    rm -f "$OUT/.art.png"
}

if [ -n "$MP3ENC" ]; then
    have tone-cbr.mp3       || gen_mp3 "$OUT/tone-cbr.mp3" "$OUT/tone-short-1.wav" cbr
    have tone-vbr.mp3       || gen_mp3 "$OUT/tone-vbr.mp3" "$OUT/tone-long.wav"    vbr
    have tone-art-green.mp3 || gen_art_mp3 "$OUT/tone-art-green.mp3" \
                                   "$OUT/tone-short-3.wav" 40 170 90 "Green Art Test" "Art Tester"
elif ! have tone-cbr.mp3 || ! have tone-vbr.mp3 || ! have tone-art-green.mp3; then
    # Only when a file is missing: an earlier corpus without an encoder is fine.
    echo "note: neither lame nor ffmpeg found — skipping the MP3 files." >&2
    echo "      brew install lame, then re-run, to cover the app's headline format." >&2
fi

ls -lh "$OUT"
