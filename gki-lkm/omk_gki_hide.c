// SPDX-License-Identifier: GPL-2.0
/*
 * omk_gki_hide.c - Minimal standalone GKI LKM companion for CustomMyKeymint
 *
 * Features (safe, KMI-friendly GKI APIs only):
 *  1. Replaces /proc/cmdline with a sanitized Verified Boot view
 *     (verifiedbootstate=green, device_state=locked, optional custom vb_hash)
 *     while keeping the original entry restorable on module unload.
 *  2. Optionally sanitizes init_uts_ns.name.release to strip -dirty / -ksu tags
 *     (or applies a custom release string via module parameter).
 *  3. Optionally hides itself from /proc/modules after initialization (hide_self=1).
 *
 * Build against any Android GKI 5.10 / 5.15 / 6.1 / 6.6 kernel tree:
 *   make KDIR=/path/to/gki-out ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LLVM=1
 */

#include <linux/init.h>
#include <linux/kernel.h>
#include <linux/list.h>
#include <linux/module.h>
#include <linux/moduleparam.h>
#include <linux/proc_fs.h>
#include <linux/seq_file.h>
#include <linux/slab.h>
#include <linux/string.h>
#include <linux/utsname.h>
#include <linux/version.h>

MODULE_LICENSE("GPL");
MODULE_AUTHOR("CustomMyKeymint");
MODULE_DESCRIPTION("GKI cmdline/uname sanitizer companion LKM");
MODULE_VERSION("1.0");

static char *vb_hash = "";
module_param(vb_hash, charp, 0400);
MODULE_PARM_DESC(vb_hash, "Optional 64-hex vbmeta digest override for /proc/cmdline");

static char *spoof_release = "";
module_param(spoof_release, charp, 0400);
MODULE_PARM_DESC(spoof_release, "Optional utsname release override (empty = auto strip -dirty/-ksu)");

static bool spoof_cmdline = true;
module_param(spoof_cmdline, bool, 0400);
MODULE_PARM_DESC(spoof_cmdline, "Sanitize /proc/cmdline Verified Boot flags (default: true)");

static bool spoof_uname = true;
module_param(spoof_uname, bool, 0400);
MODULE_PARM_DESC(spoof_uname, "Sanitize uname -r release string (default: true)");

static bool hide_self = false;
module_param(hide_self, bool, 0400);
MODULE_PARM_DESC(hide_self, "Hide module from /proc/modules after load (disables rmmod)");

static char *g_clean_cmdline;
static bool g_cmdline_replaced;
static char g_orig_release[__NEW_UTS_LEN + 1];
static bool g_uname_changed;

static bool is_valid_hex64(const char *s)
{
	size_t i;

	if (!s || strlen(s) != 64)
		return false;
	for (i = 0; i < 64; i++) {
		char c = s[i];
		if (!((c >= '0' && c <= '9') ||
		      (c >= 'a' && c <= 'f') ||
		      (c >= 'A' && c <= 'F')))
			return false;
	}
	return true;
}

static char *build_clean_cmdline(const char *src)
{
	size_t cap = strlen(src) + 256;
	char *dup, *cur, *tok, *out;
	size_t pos = 0;
	bool valid_vbh = is_valid_hex64(vb_hash);

	dup = kstrdup(src, GFP_KERNEL);
	if (!dup)
		return NULL;

	out = kzalloc(cap, GFP_KERNEL);
	if (!out) {
		kfree(dup);
		return NULL;
	}

	cur = dup;
	while ((tok = strsep(&cur, " \t\r\n")) != NULL) {
		const char *rep = tok;
		char vbh_buf[96];

		if (*tok == '\0')
			continue;

		if (strncmp(tok, "androidboot.verifiedbootstate=", 30) == 0)
			rep = "androidboot.verifiedbootstate=green";
		else if (strncmp(tok, "androidboot.vbmeta.device_state=", 32) == 0)
			rep = "androidboot.vbmeta.device_state=locked";
		else if (strncmp(tok, "androidboot.flash.locked=", 25) == 0)
			rep = "androidboot.flash.locked=1";
		else if (strncmp(tok, "androidboot.veritymode=", 23) == 0)
			rep = "androidboot.veritymode=enforcing";
		else if (strncmp(tok, "androidboot.warranty_bit=", 25) == 0)
			rep = "androidboot.warranty_bit=0";
		else if (valid_vbh && strncmp(tok, "androidboot.vbmeta.digest=", 26) == 0) {
			scnprintf(vbh_buf, sizeof(vbh_buf),
				  "androidboot.vbmeta.digest=%s", vb_hash);
			rep = vbh_buf;
		}

		if (pos > 0 && pos + 1 < cap)
			out[pos++] = ' ';
		pos += scnprintf(out + pos, cap - pos, "%s", rep);
	}

	kfree(dup);
	return out;
}

static int omk_cmdline_show(struct seq_file *m, void *v)
{
	seq_puts(m, g_clean_cmdline ? g_clean_cmdline : saved_command_line);
	seq_putc(m, '\n');
	return 0;
}

static int omk_cmdline_open(struct inode *inode, struct file *file)
{
	return single_open(file, omk_cmdline_show, NULL);
}

#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 6, 0)
static const struct proc_ops omk_cmdline_ops = {
	.proc_open    = omk_cmdline_open,
	.proc_read    = seq_read,
	.proc_lseek   = seq_lseek,
	.proc_release = single_release,
};
#else
static const struct file_operations omk_cmdline_ops = {
	.open    = omk_cmdline_open,
	.read    = seq_read,
	.llseek  = seq_lseek,
	.release = single_release,
};
#endif

static void strip_token(char *buf, const char *needle)
{
	char *p;
	size_t nlen = strlen(needle);

	while ((p = strstr(buf, needle)) != NULL)
		memmove(p, p + nlen, strlen(p + nlen) + 1);
}

static void apply_uname_sanitize(void)
{
	char tmp[__NEW_UTS_LEN + 1];

	strscpy(g_orig_release, init_uts_ns.name.release, sizeof(g_orig_release));

	if (spoof_release && spoof_release[0] != '\0') {
		strscpy(tmp, spoof_release, sizeof(tmp));
	} else {
		strscpy(tmp, g_orig_release, sizeof(tmp));
		strip_token(tmp, "-dirty");
		strip_token(tmp, "-ksu");
		strip_token(tmp, "-KSU");
		strip_token(tmp, "-sukisu");
		strip_token(tmp, "-SukiSU");
		strip_token(tmp, "-kernelsu");
		strip_token(tmp, "-susfs");
	}

	if (strcmp(tmp, g_orig_release) != 0) {
		strscpy(init_uts_ns.name.release, tmp, sizeof(init_uts_ns.name.release));
		g_uname_changed = true;
		pr_info("omk_gki_hide: uname release sanitized -> %s\n", tmp);
	}
}

static int __init omk_gki_hide_init(void)
{
	if (spoof_cmdline && saved_command_line) {
		g_clean_cmdline = build_clean_cmdline(saved_command_line);
		if (g_clean_cmdline) {
			remove_proc_entry("cmdline", NULL);
			if (proc_create("cmdline", 0444, NULL, &omk_cmdline_ops)) {
				g_cmdline_replaced = true;
				/* Pin module while /proc/cmdline references our proc_ops. */
				try_module_get(THIS_MODULE);
				pr_info("omk_gki_hide: /proc/cmdline sanitized\n");
			} else {
				pr_err("omk_gki_hide: failed to recreate /proc/cmdline\n");
				kfree(g_clean_cmdline);
				g_clean_cmdline = NULL;
			}
		}
	}

	if (spoof_uname)
		apply_uname_sanitize();

	if (hide_self) {
		list_del_init(&THIS_MODULE->list);
		pr_info("omk_gki_hide: module hidden from /proc/modules\n");
	}

	return 0;
}

static void __exit omk_gki_hide_exit(void)
{
	if (g_uname_changed) {
		strscpy(init_uts_ns.name.release, g_orig_release,
			sizeof(init_uts_ns.name.release));
	}
	kfree(g_clean_cmdline);
	g_clean_cmdline = NULL;
}

module_init(omk_gki_hide_init);
module_exit(omk_gki_hide_exit);
