# Third-party notices

OnIt's own code is under the [MIT licence](LICENSE). These parts belong to others.

## Inside the app

| Part | By | Licence |
| --- | --- | --- |
| [Cua Driver](https://github.com/trycua/cua) 0.87.0, with `--with-driver` | Cua AI, Inc. | MIT |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.8 | FluidInference | Apache 2.0 |
| [Bricolage Grotesque](app/Resources/Fonts/BricolageGrotesque-OFL.txt) | its authors, named in the licence file | SIL Open Font License 1.1 |
| [Instrument Sans](app/Resources/Fonts/InstrumentSans-OFL.txt) | its authors, named in the licence file | SIL Open Font License 1.1 |
| Rust crates, listed in [`core/Cargo.lock`](core/Cargo.lock) | their authors | MIT, Apache 2.0, ISC, BSD, Unicode 3.0, Zlib and CDLA-Permissive 2.0 |

`app/build.sh` copies the licence files of Cua Driver and FluidAudio, with the notices for what they contain in turn, into `OnIt.app/Contents/Resources/Licences`.

## Downloaded when first used

These models are not in this repository or in the app.

| Model | By | Licence |
| --- | --- | --- |
| [Parakeet Ultra](https://huggingface.co/FluidInference/parakeet-ultra-coreml), speech to text | NVIDIA, [Moondream](https://huggingface.co/moondream/parakeet-ultra) and FluidInference | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| [Kokoro 82M](https://huggingface.co/FluidInference/kokoro-82m-coreml), text to speech | [hexgrad](https://huggingface.co/hexgrad/Kokoro-82M), converted by FluidInference | Apache 2.0 |
