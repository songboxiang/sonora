import "dart:async";
import "dart:ffi";
import "dart:typed_data";

import "package:ffi/ffi.dart";

import "../audio/lms_fft.dart";
import "../audio/quality.dart";

/// Reader for squeezelite's `-v` visualization export.
///
/// The core writes 16-bit stereo PCM into a process-shared POSIX shm ring.
/// This class only observes it; it never changes the audio output path.
/// Offsets are the macOS layout verified against squeezelite 2.0.0-1610:
/// rwlock(200), buf_size@200, buf_index@204, running@208, rate@212,
/// updated@216, buffer@224 (16384 int16 samples).
class LmsVisReader {
  LmsVisReader({
    required this.shmName,
    this.barCount = 32,
    // SoLoud dispatches an FFT packet about every 12 ms. Match that cadence
    // so the two libraries animate at the same speed.
    this.interval = const Duration(milliseconds: 12),
    this.onBars,
  }) : _smoother = SpectrumSmoother(barCount);

  final String shmName;
  final SpectrumSmoother _smoother;
  final int barCount;
  final Duration interval;
  final void Function(List<double>? bars)? onBars;

  Timer? _timer;
  int _fd = -1;
  Pointer<Void> _addr = nullptr;

  static const int _oRdwr = 2;
  static const int _protRead = 1;
  static const int _protWrite = 2;
  static const int _mapShared = 1;
  static const int _structSize = 32992;
  static const int _bufSizeOffset = 200;
  static const int _bufIndexOffset = 204;
  static const int _runningOffset = 208;
  static const int _updatedOffset = 216;
  static const int _bufferOffset = 224;
  static const int _bufferSamples = 16384;
  static const int _fftFrames = 2048;

  void start() {
    if (_timer != null) return;
    _open();
    _timer = Timer.periodic(interval, (_) => _tick());
    _tick();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _close();
    onBars?.call(null);
  }

  void _open() {
    if (_fd >= 0 && _addr != nullptr) return;
    _Native.ensure();
    final name = shmName.toNativeUtf8();
    try {
      _fd = _Native.shmOpen(name.cast<Int8>(), _oRdwr, 0);
    } catch (_) {
      _fd = -1;
    } finally {
      malloc.free(name);
    }
    if (_fd < 0) return;

    final p = _Native.mmap(
      nullptr,
      _structSize,
      _protRead | _protWrite,
      _mapShared,
      _fd,
      0,
    );
    // A read-only mapping is not enough: pthread_rwlock_rdlock writes the
    // lock word and faults with SIGBUS on macOS.
    if (p.address == -1) {
      _Native.closeFd(_fd);
      _fd = -1;
      return;
    }
    _addr = p;
  }

  void _close() {
    if (_addr != nullptr) {
      _Native.munmap(_addr, _structSize);
      _addr = nullptr;
    }
    if (_fd >= 0) {
      _Native.closeFd(_fd);
      _fd = -1;
    }
  }

  void _tick() {
    try {
      _open();
      if (_addr == nullptr) {
        onBars?.call(null);
        return;
      }
      final base = _addr.cast<Uint8>();
      final bufSize = _at<Uint32>(base, _bufSizeOffset).value;
      final index = _at<Uint32>(base, _bufIndexOffset).value;
      final running = _at<Uint8>(base, _runningOffset).value != 0;
      final updated = _at<Int64>(base, _updatedOffset).value;
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

      if (bufSize != _bufferSamples || !running) {
        onBars?.call(null);
        return;
      }
      if (updated > 0 && now - updated > 5) {
        // Core restarted and left us attached to the old segment.
        _close();
        onBars?.call(null);
        return;
      }

      final available = bufSize ~/ 2;
      final frames = available < _fftFrames ? available : _fftFrames;
      final mono = Float32List(frames);
      if (_Native.rdlock(_addr) != 0) return;
      try {
        for (var j = 0; j < frames; j++) {
          final back = 2 * (frames - j);
          final li = _wrap(index - back, bufSize);
          final ri = _wrap(index - back + 1, bufSize);
          final l = _at<Int16>(base, _bufferOffset + li * 2).value;
          final r = _at<Int16>(base, _bufferOffset + ri * 2).value;
          // Both samples are int16; average and scale to -1..1 before FFT.
          mono[j] = (l + r) / 65536.0;
        }
      } finally {
        _Native.unlock(_addr);
      }

      final fft = lmsSpectrum(mono);
      // Broadband music has tiny linear FFT magnitudes; a dB mapping makes
      // quiet passages visible without a fixed gain that clips transients.
      onBars?.call(
        _smoother.apply(shapeDisplayBars(fftToDisplayBars(fft, barCount))),
      );
    } catch (_) {
      // Visualization is strictly best-effort; never surface a core failure.
      onBars?.call(null);
    }
  }

  static int _wrap(int value, int size) => ((value % size) + size) % size;

  static Pointer<T> _at<T extends NativeType>(
    Pointer<Uint8> base,
    int offset,
  ) => Pointer<T>.fromAddress(base.address + offset);
}

// Newer Dart FFI separates native signatures (typed integers) from the Dart
// facing signatures (plain int). Keeping both avoids implicit conversions.
typedef _ShmOpenNative = Int32 Function(Pointer<Int8>, Int32, Int32);
typedef _ShmOpenDart = int Function(Pointer<Int8>, int, int);
typedef _MmapNative = Pointer<Void> Function(
  Pointer<Void>,
  IntPtr,
  Int32,
  Int32,
  Int32,
  Int64,
);
typedef _MmapDart = Pointer<Void> Function(
  Pointer<Void>,
  int,
  int,
  int,
  int,
  int,
);
typedef _MunmapNative = Int32 Function(Pointer<Void>, IntPtr);
typedef _MunmapDart = int Function(Pointer<Void>, int);
typedef _CloseNative = Int32 Function(Int32);
typedef _CloseDart = int Function(int);
typedef _LockNative = Int32 Function(Pointer<Void>);
typedef _LockDart = int Function(Pointer<Void>);

class _Native {
  static bool _loaded = false;
  static late final _ShmOpenDart shmOpen;
  static late final _MmapDart mmap;
  static late final _MunmapDart munmap;
  static late final _CloseDart closeFd;
  static late final _LockDart rdlock;
  static late final _LockDart unlock;

  static void ensure() {
    if (_loaded) return;
    final lib = DynamicLibrary.open("/usr/lib/libSystem.B.dylib");
    shmOpen = lib.lookupFunction<_ShmOpenNative, _ShmOpenDart>("shm_open");
    mmap = lib.lookupFunction<_MmapNative, _MmapDart>("mmap");
    munmap = lib.lookupFunction<_MunmapNative, _MunmapDart>("munmap");
    closeFd = lib.lookupFunction<_CloseNative, _CloseDart>("close");
    rdlock = lib.lookupFunction<_LockNative, _LockDart>(
      "pthread_rwlock_rdlock",
    );
    unlock = lib.lookupFunction<_LockNative, _LockDart>(
      "pthread_rwlock_unlock",
    );
    _loaded = true;
  }
}
