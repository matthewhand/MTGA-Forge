# Build provenance and runtime branding

The package manifest records the wrapper commit and sanitized repository, the companion artifact SHA-256,
and the original client assembly SHA-256. A companion checkout commit describes the source tree present
at packaging time. Source attestation remains a separate field.

The launcher resolves the project repository and tile asset base separately.
Set \`MTGAFORGE_REPOSITORY\` to a GitHub \`owner/repository\` or set
\`MTGAFORGE_TILE_ASSET_BASE_URL\` to an HTTPS directory. The environment takes
precedence over \`branding.json\` in the Forge data directory and the package defaults.
These options leave the package's provenance and signed update channel independent.
