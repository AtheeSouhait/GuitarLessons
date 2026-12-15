"""Only allow the relative links in the versioned Sparkle framework."""
from pathlib import Path


def framework_link(app, path):
    fw = app / 'Contents/Frameworks/Sparkle.framework'
    if not path.is_relative_to(fw):
        return False
    rel = path.relative_to(fw)
    if rel == Path('Versions/Current'):
        target = Path('B')
    elif str(rel) in {'Autoupdate', 'Headers', 'Modules', 'PrivateHeaders', 'Resources',
                      'Sparkle', 'Updater.app', 'XPCServices'}:
        target = Path('Versions/Current') / rel
    else:
        return False
    return path.readlink() == target and path.resolve(strict=True).is_relative_to(fw.resolve())
