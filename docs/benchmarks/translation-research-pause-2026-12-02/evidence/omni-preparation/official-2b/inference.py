"""Native-format inference after downloading the complete repository."""
from pathlib import Path
import argparse


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--model-dir', required=True)
    parser.add_argument('--task', required=True,
                        choices=['zh_asr', 'en_asr', 'en_to_zh', 'zh_to_en', 'image', 'text'])
    parser.add_argument('--prompt', required=True, help='Instruction; audio requires one <audio> per file')
    parser.add_argument('--audio', nargs='+')
    parser.add_argument('--image')
    parser.add_argument('--max-new-tokens', type=int, default=4096, help='Image/text token limit; audio keeps 256')
    args = parser.parse_args()
    if args.task not in ('text', 'image') and (not args.audio or args.prompt.count('<audio>') != len(args.audio)):
        parser.error('Audio tasks require --audio and one <audio> per file in --prompt')
    if args.task == 'image' and not args.image:
        parser.error('Image task requires --image')
    from index_omni import IndexTranslateOmni
    model = IndexTranslateOmni.from_pretrained(args.model_dir,
        load_visual=args.task == 'image', load_zh_asr=args.task == 'zh_asr')
    if args.task == 'image':
        messages = [{'role': 'user', 'content': [
            {'type': 'image', 'image': str(Path(args.image).expanduser().resolve())},
            {'type': 'text', 'text': args.prompt}]}]
        output = model.image_generate(messages, max_new_tokens=args.max_new_tokens)
    elif args.task == 'text':
        output = model.text_generate([{'role': 'user', 'content': args.prompt}],
                                     max_new_tokens=args.max_new_tokens)
    else:
        output = model.audio_generate(args.prompt, args.audio, task=args.task)
    print(output)


if __name__ == '__main__':
    main()
