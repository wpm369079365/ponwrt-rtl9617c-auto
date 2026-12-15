#
# Minimal LuCI entry for honk full (embedded dashboard on port 9527).
# No luci-lib-daeuniverse dependency: the full core serves its own UI.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-honk
PKG_VERSION:=1.0.0
PKG_RELEASE:=1
PKG_LICENSE:=GPL-3.0-or-later

LUCI_TITLE:=LuCI support for honk
LUCI_DEPENDS:=+honk
LUCI_PKGARCH:=all

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
