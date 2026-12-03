# Configure optional Arena Home artwork

Forge continues to supply each event's title and action. The bridge looks for
an operator-supplied PNG in the Forge data directory's \`art\` folder, then
in the package's optional \`patcher/home-art\` directory. With neither image
available, the corresponding native art remains available. The featured
event can use the existing packaged Forge logo.

| Slot | PNG |
| --- | --- |
| Discord carousel | \`forge-discord.png\` |
| Premier Draft Star Trek | \`draft-star-trek.png\` |
| Premier Draft Vintage Cube | \`draft-vintage-cube.png\` |
| Archenemy Sparky | \`featured-event.png\` |

Use original or properly licensed PNGs up to 1 MiB and 2048 pixels per dimension.
Restart the patched client after changing a file. Lookups are cached for its process lifetime.

The optional \`tools/stage-project-art.ps1\` command stages a PNG from the
configured HTTPS base into the selected Forge data folder. It accepts
\`-Data\`, \`-Tile\`, an optional \`-AssetName\` and an optional \`-ExpectedSha256\`.
The bridge subsequently loads that local file.
