# SurfacePHP QR Scanner

Android plugin for one-shot camera scans. Requires the SurfacePHP Android
builder with `zxing-core` library support. Install `surfacephp/qr-scanner`
from the private Composer repository and rebuild your APK.

```php
use Surface\QrScanner\QrScanner;

QrScanner::scan()->then(
    static function (?string $text) use ($result): void {
        $result->set($text ?? 'Cancelled');
    },
    static function (Throwable $error) use ($result): void {
        $result->set($error->getMessage());
    },
);
```

`scan()` reads QR only. `scan(includeBarcodes: true)` also accepts ZXing
formats such as Code 128 and EAN-13. Both return a `NativeRequest`.
The plugin requests camera access on demand. Cancellation and leaving the
foreground resolve to `null`; permission denial and camera errors reject.
Decoding runs locally. Surface Go forwards only the result to the PHP worker.

The Android builder caches ZXing Core 3.5.3 (Apache-2.0) after verifying
its SHA-256. Run the decoder regression after the first build:

```sh
jar="${XDG_CACHE_HOME:-$HOME/.cache}/surfacephp/android/zxing-core-3.5.3.jar"
out="$(mktemp -d)"
javac --release 8 -cp "$jar" -d "$out" android/Decoder.java tests/DecoderTest.java
java -cp "$out:$jar" dev.surfacephp.plugins.scanner.DecoderTest
```
