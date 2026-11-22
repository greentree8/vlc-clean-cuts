# Community filters

Each file here is a Clean Cuts filter for one movie or episode:

```
filters/<title-slug>/<s01e02 | year>.json
```

Examples: `filters/the-office/s02e05.json`, `filters/top-gun-maverick/2022.json`.

You don't need to write these by hand. In VLC, open the Clean Cuts window, mark the scenes, and press **Export to share**. The status line tells you the file's location and the path to use here. See [Contributing a filter](../README.md#contributing-a-filter) in the main README.

`index.json` at the repository root is rebuilt automatically from these files. Don't edit it by hand.
