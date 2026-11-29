# WLAN #8 - Arbeitsplan GS101 PCIe-Treiber (Supervisor-Vorbereitung 2026-11-29)

Owner-Anweisung: nicht vorsichtig verwalten, sondern das WLAN-Modul zum Laufen bringen. Hartes Ziel: BCM4389 wird auf PCIe RC1 enumeriert, bcmdhd erzeugt wlan0. Ein Neustart des Handys ist normal und kein Drama (`fastboot reboot` bzw. Owner drueckt Power+VolDown). Kein Flash noetig fuer Modul-Tests.

## Vorbereitet (Supervisor, alles gemessen)
1. Googles Original-PCIe-Treiber liegt lokal: `/home/gregor/phone-second-life-data/mb010/gs-soc-src/soc-gs` (android-gs-raviole-6.1-android15-qpr2, 5c48566f).
   - `drivers/pci/controller/dwc/pcie-exynos-rc.c` (5933 Zeilen), `pcie-exynos-gs101-rc-cal.c` (PHY-Tabelle, 489 Zeilen), `pcie-exynos-common.h`, `pcie-exynos-rc.h`.
   - Unser `pci-exynos.c` ist der Mainline-Exynos5433-Treiber: er kennt weder PMU-Isolation (0x3ec4), noch PHY-Config, noch PERST-GPIO, noch WL_REG_ON. Deshalb kommt nie ein Link.
2. Googles Poweron-Reihenfolge (pcie-exynos-rc.c, `exynos_pcie_rc_poweron` Z.3792, `exynos_pcie_rc_establish_link` Z.3536, `exynos_pcie_phy_isolation` Z.393):
   a. WL_REG_ON (gpp14-2, Property `wl_reg_on` am wifi-Knoten / `pcie,wlan-gpio`) = HIGH
   b. PMU 0x3ec4: PHY-Isolation auf BYPASS: bit0 = 1 (`PCIE_PHY_BYPASS`=1, `PCIE_PHY_ISOLATION`=0, mask 0x1)
   c. Clocks an (cmu_hsi2), PCIe-Pins active
   d. `phy_all_pwrdn_clear` (cal.c Z.69): phy+0xD8=0x28, dann phy+0x404/0x408/0x40C/0x800/0x804/0xA40-0xA50/0x1000/0x1004/0x1240-0x1250 = 0
   e. `exynos_pcie_rc_pcie_phy_config` (cal.c Z.106ff): CMN/INIT/PORT-Resets ueber elbi+0x1400/0x1404/0x1408, PHY-Register-Tabelle, PLL/CDR
   f. establish_link: PMU 0x3ec4 |= 0x400 (rmw 0x400), udbg(0xC800)=0x421 fuer ch 1, phy+0x32C=0, DBI 0x890=0x12000 (EQ off), PERST (gpph2-0, `reset-gpios`) = 1, warten perst_delay_us, ELBI APP_REQ_EXIT_L1/Q-Channel/NAK Register, `dw_pcie_setup_rc`, LTSSM enable (elbi 0x02c = 1), warten bis LTSSM-State == L0; bei Timeout PERST 0 und Retry (max 10)
   g. danach `pci_rescan_bus`, EP ist BCM4389 (ep-device-type = 1)
3. Reale Raven-DT-Werte stehen schon im laufenden DT (Bootloader-Overlay zusaetzlich angewendet): `ep-device-type=1`, `use-ia`, `use-l1ss`, `use-phy-isol-en` (Google-Property, String "true"; Variable `use_phy_isol_con`), `use-sicd`, `pcie,wlan-gpio=<&gpp14 2 1>`, `reset-gpios=<&gph2 0 1>`, `pmu-offset=0x3ec4`, `ch-num=1`, `reg-names = elbi, phy, sysreg, dbi, pcs, config, ia`.
4. Befund aus `live-pcie-probe-root-cause-analysis.md` stimmt: Probe-Defer kommt von `pinctrl-0` = 5 phandles, davon 3 tote Anker (0x1a5/1a6/1a7 = cfg_wlanen, wlan_host_wake, wlan_dev_wake aus dem Bootloader-Overlay `fragment@9`). Gemessene Bank-Zuordnung (pinctrl-exynos-arm64.c): `gpp14` (WL_REG_ON gpp14-2) = pinctrl_peric0 = Anker `pinctrl_4`; `gph2` (PERST gph2-0, wlan_dev_wake gph2-5) = pinctrl_hsi2 = Anker `pinctrl_7`; `gpa7` (wlan_host_wake gpa7-0) = pinctrl_far_alive = Anker `pinctrl_1`. Die drei Overlay-Knoten cfg_wlanen/wlan_host_wake/wlan_dev_wake sollen also unter pinctrl_peric0 / pinctrl_far_alive / pinctrl_hsi2 landen. Genau dort haengt der Bootloader sie nicht an, weil die Anker leere Stub-Knoten sind.
   - Beste Loesung (kein Flash der Overlays): die Anker-Phandles NICHT von vendor_boot ueberschreiben lassen, sondern im DTS die Anker-Knoten `pinctrl_1`, `pinctrl_4`, `pinctrl_7` als echte Aliase auf die passenden Pin-Controller darstellen ODER im Treiber toleranter sein: in `exynos_pcie_probe()` pinctrl nicht ueber den Treiber-Core binden lassen (`pinctrl-0` wird vom Driver-Core vor probe gebunden -> Defer). Alternative ohne DT-Aenderung: `pinctrl-names`/`pinctrl-0` per Overlay-Fixup im DTB entfernen und im Treiber `pinctrl_get_select` mit den zwei gueltigen Staten (clkreq, perst) selbst aufrufen.
   - Pruefe, ob eine Aenderung nur in `vendor_boot_a` (DT) noetig ist. Das waere ein Flash, dann gelten die Regeln unten.

## Auftrag (Reihenfolge)
A. Sofort, ohne Flash: Treiber `pci-exynos.c` zu einem GS101-Treiber erweitern: DT-Property `use-phy-isol-en` (Google-Property, String "true"; Variable `use_phy_isol_con`) + `samsung,pmu-syscon` + `pmu-offset` lesen, PHY-Isolation, `phy_all_pwrdn_clear`, `phy_config`, PERST/WL_REG_ON, Link-Training nach Googles Sequenz (cal.c Registerfolge 1:1 uebernehmen, nicht neu erfinden). Als Modul `pci-exynos.ko` bauen (vermagic 7.3.0-rc6-gs101).
B. Testprotokoll fuer Live-Test auf dem Handy (wichtig, ein Fehlgriff friert den Kernel ein):
   - VOR jedem riskanten Schritt Watchdog scharf schalten: `exec 3>/dev/watchdog0` (Treiber s3c2410-wdt, Timeout 30 s, wdctl: Timeout 30). Wird nicht gefuettert, resettet das Handy nach 30 s selbst und bootet wieder. Nach dem Test: `printf V >&3; exec 3>&-` (magic close) bzw. weiterfuettern. NICHT vergessen: Watchdog erst nach erfolgreichem Test wieder schliessen.
   - Einzelschritte mit `dmesg -w` auf einer zweiten SSH-Sitzung. Erst `insmod`, dann pruefen `ls /sys/bus/pci/devices`, `cat /sys/kernel/debug/devices_deferred`.
   - Vorher Rollback-Image sichern (cand14/cand18 liegen unter /home/gregor/phone-second-life-data/mb010/cand-images/).
C. Wenn Link kommt: `modprobe bcmdhd` mit passenden Pfaden (`fw_bcmdhd.bin`, `bcmdhd.cal`, `bcmdhd_clm.blob`, siehe /lib/firmware), `dmesg`, `ip link` -> wlan0. Dann AP-Verbindung (wpa_supplicant/iwd), DHCP, Ping.
D. Persistenz: `/etc/modules-load.d/gs101-wireless.conf` darf `pci_exynos` erst enthalten, wenn der Treiber beim Boot nicht mehr haengt. Bis dahin Autoload ENTFERNEN. Reboot-Test.
E. Wenn ein DT-Fix (Anker/pinctrl) nur per vendor_boot_a loesbar ist: ein Flash pro bewiesener Hypothese, nur boot_a/vendor_boot_a, Backup vorher, 90 s SSH-Check danach. Kein bootloader/vbmeta/efs/persist/modem, kein Relock.

## Regeln
- Keine neuen Issues, keine Duplikate. Ergebnisse als Kommentar in #8, Evidenz unter Documentation/gs101/evidence/issue8-wireless/, uncommittete 54 Zeilen in `pci-exynos.c` sind dein Stand: weiter darauf aufbauen, committen sobald es baut.
- Keine Firmware-Blobs committen (Quelle + Hash dokumentieren).
- Kein "fertig" ohne Messung: Beleg = `ip link` zeigt wlan0, `iw dev wlan0 link`, Ping ueber wlan0.
- #11 GPU parallel nicht anfassen, die macht der Supervisor.
