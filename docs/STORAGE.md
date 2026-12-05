# 磁盘挂载与扩容

入口：「系统管理 → 存储与磁盘 → 磁盘挂载与扩容」或 `keine disks`。由 root 手动执行，不增加后台任务。同级页面提供 Swap、存储概览、空间分析和 fstab 检查。

## 支持范围

支持普通 sd/vd/xvd/NVMe 磁盘和分区上的 ext4、XFS。拒绝只读设备、有下级分区的整盘、有 holder 的设备、LVM、RAID、加密卷和 loop；复杂存储使用原生管理工具。UUID 必须可唯一解析，不能用克隆出的重复 UUID 猜测目标。

按操作检查 `lsblk`、`blkid`、`findmnt`、`blockdev`、`wipefs`、`flock` 等原生工具。空白初始化另需 `fuser` 和 `mkfs.ext4`，扩分区需 `growpart`（Debian/Ubuntu 的 `cloud-guest-utils`）和 `sfdisk`，扩文件系统需 `resize2fs` 或 `xfs_growfs`。缺少工具时提示停止，不静默安装。

## 挂载已有文件系统

设备必须未挂载、未被 fstab 引用；挂载点只允许 `/mnt/名称` 或 `/srv/名称`，父目录和已有空目录须为 root 所有且不能被组或其他用户写入，不接受符号链接，不遮盖已有文件。

保留 fstab 原条目，新增按 UUID 标识的项目条目，选项为 `defaults,nofail,nodev,nosuid,x-systemd.device-timeout=10s`。这是用户主动配置的开机挂载；`nofail` 允许系统在设备缺失时继续启动，并不代表磁盘此时可用。

保存后原生校验 fstab、刷新 systemd、执行挂载，核对设备号、文件系统和可写状态。失败恢复本次操作前的 fstab，并尝试卸载本次挂载。无法补偿时提示人工检查，不强制卸载。不能承诺断电、SIGKILL 或文件系统故障下的自动恢复。

移除仅处理有项目记录且 fstab 未被外部改动的条目；正常卸载，忙碌时停止并恢复 fstab。不格式化、不删除磁盘数据，空挂载点目录也保留。已有外部挂载不接管；外部修改后停止覆盖。

## 空白设备初始化

只有无已知文件系统/分区签名、无子设备、无挂载和打开进程的设备才能进入初始化。必须输入完整设备路径确认，使用不带强制选项的 `mkfs.ext4`，完成后验证类型和 UUID。

没有签名不等于设备从未存过数据。格式化不可撤销，不自动分区、擦签名或处理已有文件系统；初始化完成后再从挂载入口添加。

## 扩分区与文件系统

1. 先在云平台扩大磁盘，确认内核能够识别，备份重要数据。
2. 选择设备，要求 ext4/XFS 只有一个可写挂载点；系统根分区符合条件时也可以选择。
3. 分区设备通过 `growpart -N` 生成计划。可增长时先保存首次分区表文本，再使用 `growpart --update on`，核对内核分区容量已经增加后才扩文件系统。`NOCHANGE` 则只尝试扩文件系统。
4. ext4 调用 `resize2fs`，XFS 调用 `xfs_growfs -d`；展示 `df` 前后容量，容量未增加时如实提示。

分区表记录位于 `/var/lib/keine/storage-expansion/UUID.before`，仅是首次人工排障资料，不能替代数据备份。扩容不自动缩回，不把分区表记录作为一键恢复入口。分区更新或文件系统扩容失败可能留下部分扩容，停止后需检查，修复后可以重试。不会扩 LVM/PV/LV、缩容、重排分区或调整 RAID。

## 撤销与卸载

fstab 使用首次基线和外部修改检测。恢复中心遇到仍有项目挂载条目时停止整份 fstab 撤销，须先在磁盘菜单逐项移除，避免卸载业务磁盘。仅卸载程序保留挂载和数据；清除状态后失去归属记录，需要原生管理。格式化及扩容不纳入通用撤销。

离线替身测试覆盖 UUID 重复、只读设备、空白检查、挂载失败回退、忙卸载、外部修改和分阶段扩容失败。尚未在真实 Linux 块设备上执行验证，不把离线通过描述为生产磁盘验证通过。

接口依据：[growpart 官方实现](https://github.com/canonical/cloud-utils/blob/main/bin/growpart)、[resize2fs](https://man7.org/linux/man-pages/man8/resize2fs.8.html)、[xfs_growfs](https://man7.org/linux/man-pages/man8/xfs_growfs.8.html)、[findmnt](https://man7.org/linux/man-pages/man8/findmnt.8.html)。
