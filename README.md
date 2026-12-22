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

独立包内的启动器是 `revc.sh`（与 NFS3 的 `nfs3.sh`、SDLPAL 的 `sdlpal.sh` 一致）。
Ports 菜单按 `.run` 扫描条目（`es_systems.cfg` 的扩展名规则为 `.run .RUN`），菜单入口
是设备 `/storage/roms/ports/` 顶层的 `Grand Theft Auto - Vice City.run`，内容执行
`exec "$HERE/revcport/revc.sh"`；子目录里的 `revc.sh` 不会被扫成独立条目。`gamelist.xml`
的 `<path>` 必须写同一个 `.run` 文件，原有中文名与图标才会匹配到这个条目。

## 启动器保护

公共 dispatcher `ports-launch.sh` 统一负责会话保护，启动器只在被直接运行时兜底：

- 会话锁：用 `flock` 占用 `/var/run/histb-retroarch.lock`（BusyBox 无 `-w`，改为 `-n`
  每秒轮询，最多等 10 秒，超时退出码 3）；再等
  `/proc/asound/card0/pcm0p/sub0/status` 变为 `closed`（最多 8 秒，超时退出码 3），
  避免与 RetroArch/PPSSPP/前端抢同一路 PCM。
- 画面：调用 `/opt/emuelec/bin/histb-fb-alpha` 记录原 alpha 并设为不透明，退出时通过
  `EXIT` trap 恢复。引擎以子进程（非 `exec`）运行，收到 HUP/INT/TERM 时转发给引擎并等待
  其结束，这样 trap 一定会执行且不会留下孤儿进程。
- 控制器数据库：调用 `/opt/emuelec/bin/histb-controller-db-select`，导出
  `SDL_GAMECONTROLLERCONFIG_FILE` 与 `HISTB_GAMECONTROLLERDB`。
- dispatcher 运行时会导出 `HISTB_PORT_DISPATCHER=1`，`revc.sh` 据此跳过上述
  flock/音频/控制器/alpha 兜底，避免对同一把锁做第二次 `flock` 而卡到超时；直接运行
  `revc.sh` 时仍保留这套保护。
- 库搜索路径：`/lib/ld-linux-aarch64.so.1 --library-path "$LIBDIR:$EE_ROOT/lib:/usr/lib64:/lib64:/lib"`。
  包内库优先；旧安装的 `libasound.so.2` 只在 `/opt/emuelec/lib`，该目录不在 ld.so.conf 里，
  而 OpenAL 用 `dlopen` 加载它，所以运行时库目录必须留在搜索路径里；系统目录兜底 `libMali.so`。
- ALSA：优先使用包内 `share/alsa/alsa.conf`，缺失时回退 `/opt/emuelec/share/alsa/alsa.conf`。

EmuELEC 只负责安装此包和 Ports 菜单/控制器/会话集成。
硬件要求为 MV200、AArch64 vendor glibc 2.22、Mali fbdev/GLES2。
不能仅凭 AArch64 就将其他 libc/sysroot 的二进制混用。

运行与游戏数据路径见 [EmuELEC 集成说明](https://github.com/wes-lin/emuelec-for-hi3798/blob/main/docs/GTA.md)。独立包启动器接受游戏数据目录作为首个参数；不含个人游戏数据。
