import json
from pathlib import Path
def validate_prepared(parent, profile_name, root):
    assert profile_name == 'modern'
    assert parent == root/'Dependencies/build/index-mlx'
    assert not (parent/'IndexPython').is_symlink()
    assert not (parent/'runtime-files.json').is_symlink()
    assert not (root/'Dependencies/index-mlx.lock.json').is_symlink()
    (root/'validator-invoked.json').write_text(json.dumps({'profile':profile_name,'root':str(root)}))
    return json.loads((parent/'runtime-files.json').read_text())
