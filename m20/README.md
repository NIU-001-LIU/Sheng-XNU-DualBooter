# M20 ARM Mac comparison build

Board changes adapted from [meqinxi-hub/mi6spro](https://github.com/meqinxi-hub/mi6spro/tree/180f52a63067f7eeb0be8b7d8672ec862a56934f) against UniXNU-sheng d08f67e108. Keep charge thermal control enabled, proprietary charging authentication disabled, and cross-check dual gauge values. The two additional XNU patches set a temporary ten-minute display assertion and show the kernel meter to two decimal places. The on-screen number tracks the animation.

This builds encrypted components for offline assembly. The generated identity and data image are disposable. Do not flash the artifact directly or initialize an existing installation.
