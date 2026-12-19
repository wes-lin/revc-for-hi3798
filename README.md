# reVC / 罪恶都市 Hi3798MV200 移植

独立移植工程：固定上游源码、校验值、补丁、构建脚本、启动脚本及包检查。
源码按 `SOURCES.lock` 下载到工作区缓存，构建不读取 EmuELEC 工程或临时目录。
构建脚本也会校验并准备固定版本 CMake，无需先运行 EmuELEC 的下载脚本。

在 histb-workspace 根目录运行：

```sh
make revc REUSE_SDK=1 JOBS=4
```

或先 `make runtime REUSE_SDK=1`，再在本仓库运行 `bash build.sh`。
`bash build.sh --plan` 显示编译器和目标目录，`PORT_DESTDIR` 可指定独立安装目录。
`HISTB_WORKSPACE_ROOT` 指定工作区，外部构建可通过 `HISTB_PORT_PROFILE` 提供相同的
工具链、sysroot、公共运行库和检查工具接口。无需 `/opt/emuelec` 开发目录。

产物位于 `staging/ports/revc/`，包含引擎、启动器、运行库、ALSA 数据、许可证
和 `package.json`。包清单校验全部文件及构建输入；编译器、C 运行库、平台 Mali 库、
补丁或公共运行库变化后不会复用旧包。游戏资源和个人存档不进入本仓库。

EmuELEC 只负责安装此包和 Ports 菜单/控制器/会话集成。
硬件要求为 MV200、AArch64 vendor glibc 2.22、Mali fbdev/GLES2。
不能仅凭 AArch64 就将其他 libc/sysroot 的二进制混用。

运行与游戏数据路径见 [EmuELEC 集成说明](https://github.com/wes-lin/emuelec-for-hi3798/blob/main/docs/GTA.md)。独立包启动器接受游戏数据目录作为首个参数；不含个人游戏数据。
