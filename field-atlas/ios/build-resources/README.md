# Pinned offline build resources

`native-map-resources.zip` is the exact 4,269,166-byte map resource archive pinned in `../map-resources-pin.json`, SHA-256 `c41138242e462c10f39c2b67f72e5498aaa6acaa1e119e8bb2eb0ca95d64caa9`.

The build verifies the whole archive before extracting. Keeping the same public resource bytes here makes an application build independent of the website's current availability. The archive contains the world overview, glyph ranges and sprites, not regional downloads or user data. Font and map attribution notices also remain in `../FieldAtlas/MapAssets/licenses/`.

Sources: https://github.com/protomaps/basemaps-assets and https://github.com/protomaps/basemaps . Map data attribution: © OpenStreetMap contributors, ODbL. Noto glyphs: SIL Open Font License 1.1; sprites derive from MIT-licensed tangrams/icons. See bundled notices.

