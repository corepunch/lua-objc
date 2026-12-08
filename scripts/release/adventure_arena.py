"""Keep only the distributable Elsewhere catalog and runtime files."""

import shutil


ORIGINAL_BOOKS = frozenset({
    'bell-grew-leaves', 'blackout-at-meridian', 'blackwood-horror',
    'borrowed-tomorrows', 'house-of-the-ebb', 'last-broadcast',
    'limehouse-killings', 'museum-unsent-signals', 'pocket-weather',
    'silent-vector', 'station-minus-one', 'the-midnight-ledger', 'wondertown',
})
ORIGINAL_COVERS = frozenset({
    'borrowed-tomorrows.jpg', 'house-of-the-ebb.jpg', 'last-broadcast.png', 'limehouse.jpg',
    'museum-unsent-signals.jpg', 'pocket-weather.png', 'sanitarium.jpg',
    'silent-vector.png', 'the-midnight-ledger.jpg', 'wondertown.jpg',
})


def keep_only(directory, names):
    for path in directory.iterdir():
        if path.name in names:
            continue
        if path.is_dir():
            shutil.rmtree(path)
        else:
            path.unlink()


def prepare_workspace(workspace):
    app = workspace / 'apps/adventure-arena'
    (app / 'OriginalCatalog.lua').replace(app / 'Catalog.lua')
    keep_only(app / 'assets', ORIGINAL_COVERS)

    stories = app / 'zilscript'
    keep_only(stories, {'books', 'books-de', 'zilscript', 'zork', 'zork-de', 'LICENSE'})
    for edition, files in (('books', set()), ('books-de', {'Catalog.lua'})):
        books = stories / edition
        keep_only(books, ORIGINAL_BOOKS | files)
        for book in books.iterdir():
            if book.is_dir():
                runtime_files = {path.name for path in book.glob('*.zil')}
                keep_only(book, runtime_files | {'cover.jpg', 'portraits', 'portraits-color'})
