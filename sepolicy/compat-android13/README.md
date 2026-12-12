# Android 13 SELinux mapping steps

Unmodified copies of the AOSP platform mapping files that Android 17 no
longer ships (Apache-2.0, `system/sepolicy/private/compat/` in LineageOS 20,
`LineageOS/android_system_sepolicy` commit
`ff682209c9196248d2e3817367882908e831c395`):

| File | Maps |
| --- | --- |
| `28.0.cil` | 28.0 attributes to 29.0 types |
| `29.0.cil` | 29.0 attributes to 30.0 types |
| `30.0.cil` | 30.0 attributes to 31.0 types |
| `28.0.compat.cil` | 28.0 compatibility rules |

`../../Android.bp` stacks them under Android 17's `plat_31.0.cil` to build
`/system/etc/selinux/mapping/28.0.0.cil` for the stock vendor policy.

SHA-256:

```
c2ae86b5d2e246e196b0db36d15841277297132a91c6fdbe06c1933330399fea  28.0.cil
bd927aaa7c0b10b84dc35f8be3a4f767ae085fb042f0c8a8ddb9319fdef80561  28.0.compat.cil
b1b946fda0a07b60a35e7147ebc07112681611c539fb5762b5925ca53367ca8b  29.0.cil
ffb035e7484a855a9baa84c461175c11f7cd77fbd577ab4ea942c2aa26ba13b7  30.0.cil
```
