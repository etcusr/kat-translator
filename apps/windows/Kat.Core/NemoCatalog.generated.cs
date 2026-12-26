// Generated from assets/catalogs/android-asr.json by scripts/windows/generate-nemo-catalog.py.
namespace Kat.Core;
public static partial class NemoPackages
{
    public static IReadOnlyList<NemoModelPack> All {get;}=Array.AsReadOnly(new NemoModelPack[]{
        new("gigaam-v3-int8","GigaAM v3 · RU","gigaam","MIT","https://github.com/salute-developers/GigaAM",new[]{"ru"},new NemoFile[]{
            new("encoder.int8.onnx","https://huggingface.co/csukuangfj/sherpa-onnx-nemo-transducer-giga-am-v3-russian-2025-12-16/resolve/0424d62637b37d8b7b1eb0f75a04d78dec55fdcc/encoder.int8.onnx",224570814,"0ec54e5f130a91c0f228d21795ede10b31c992a1f73e45dcd827e843a71a9b50"),
            new("decoder.onnx","https://huggingface.co/csukuangfj/sherpa-onnx-nemo-transducer-giga-am-v3-russian-2025-12-16/resolve/0424d62637b37d8b7b1eb0f75a04d78dec55fdcc/decoder.onnx",3331651,"5d1cfef155d8e07f213bd2f3229b5f6c5c29355c7fa5c1b9eb62cb1925725254"),
            new("joiner.onnx","https://huggingface.co/csukuangfj/sherpa-onnx-nemo-transducer-giga-am-v3-russian-2025-12-16/resolve/0424d62637b37d8b7b1eb0f75a04d78dec55fdcc/joiner.onnx",1440448,"fd1d02f45c2ad3d6b67cc149811ad794ab4b020ed49a0a9e2790a8619d1cddd8"),
            new("tokens.txt","https://huggingface.co/csukuangfj/sherpa-onnx-nemo-transducer-giga-am-v3-russian-2025-12-16/resolve/0424d62637b37d8b7b1eb0f75a04d78dec55fdcc/tokens.txt",196,"17cc514451bcceac9c280068c71502f8448f99e9fb1456b8d0761651fd0392f2"),
            new("LICENSE","https://huggingface.co/csukuangfj/sherpa-onnx-nemo-transducer-giga-am-v3-russian-2025-12-16/resolve/0424d62637b37d8b7b1eb0f75a04d78dec55fdcc/LICENSE",1070,"f00de6715714c7a63d08639cdbfaa40224eefc407302614bd19f1a8b98c875aa"),
        }),
        new("parakeet-v2-en-int8","Parakeet TDT v2 · EN","parakeet","CC-BY-4.0 · NVIDIA","https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2",new[]{"en"},new NemoFile[]{
            new("encoder.int8.onnx","https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8/resolve/1ab9323565ddb038682214b292f588070a538ce2/encoder.int8.onnx",652184296,"a32b12d17bbbc309d0686fbbcc2987b5e9b8333a7da83fa6b089f0a2acd651ab"),
            new("decoder.int8.onnx","https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8/resolve/1ab9323565ddb038682214b292f588070a538ce2/decoder.int8.onnx",7257753,"b6bb64963457237b900e496ee9994b59294526439fbcc1fecf705b31a15c6b4e"),
            new("joiner.int8.onnx","https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8/resolve/1ab9323565ddb038682214b292f588070a538ce2/joiner.int8.onnx",1739080,"7946164367946e7f9f29a122407c3252b680dbae9a51343eb2488d057c3c43d2"),
            new("tokens.txt","https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8/resolve/1ab9323565ddb038682214b292f588070a538ce2/tokens.txt",9384,"ec182b70dd42113aff6c5372c75cac58c952443eb22322f57bbd7f53977d497d"),
        }),
        new("parakeet-v3-int8-20261214","Parakeet TDT v3","parakeet","CC-BY-4.0 · NVIDIA","https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3",new[]{"bg","hr","cs","da","nl","en","et","fi","fr","de","el","hu","it","lv","lt","mt","pl","pt","ro","sk","sl","es","sv","ru","uk"},new NemoFile[]{
            new("encoder.int8.onnx","https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/resolve/47ae16ffe8296c615b38407145d645adf5f9e8c0/encoder.int8.onnx",653312901,"269c3819b33395c9a85b68afa6378d76cb52ccb2f38cb9e657285c23e0a1ebe8"),
            new("decoder.int8.onnx","https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/resolve/47ae16ffe8296c615b38407145d645adf5f9e8c0/decoder.int8.onnx",11845274,"0222a86147299d4dee90edf95b6d13827edb42ad8b7c9cf0b2582f030937c0b5"),
            new("joiner.int8.onnx","https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/resolve/47ae16ffe8296c615b38407145d645adf5f9e8c0/joiner.int8.onnx",6355277,"cbd02f3696e9944970111fb439d9c3fd365a80374565f13f2b9c7007d253fc98"),
            new("tokens.txt","https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/resolve/47ae16ffe8296c615b38407145d645adf5f9e8c0/tokens.txt",93939,"d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d"),
        }),
    });
}
