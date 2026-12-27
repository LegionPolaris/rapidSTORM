# App icon

`rapidSTORM.icns` is the icon of both macOS apps. It is a rendered
super-resolution image (the Lamin B1 sample in `macos/sample/lamin-b1`)
behind the SF Symbols microscope, in the rounded-square shape of macOS icons.

To regenerate it from another rendered image:

    swift macos/icon/make-icon.swift path/to/render.png macos/icon

`make-app.sh` copies the `.icns` into the Tier 1 bundle, and
`make-swift-app.sh` takes it from there for the Tier 3 bundle.
