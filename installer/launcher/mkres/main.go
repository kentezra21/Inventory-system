// Command mkres writes the Windows resources (icon, name, version and a
// DPI-aware manifest) for one NK Flow app launcher, as a .syso file that
// `go build` links in. build-installer.ps1 runs it before each launcher build:
//
//	go run ./mkres -ico pos.ico -name "NK Flow POS" -version 1.2.0 -out rsrc_windows_amd64.syso
package main

import (
	"flag"
	"log"
	"os"

	"github.com/tc-hib/winres"
	"github.com/tc-hib/winres/version"
)

func main() {
	ico := flag.String("ico", "", "the app's .ico")
	name := flag.String("name", "NK Flow", "the app's name")
	ver := flag.String("version", "1.0.0", "the version")
	out := flag.String("out", "rsrc_windows_amd64.syso", "the .syso to write")
	flag.Parse()

	f, err := os.Open(*ico)
	if err != nil {
		log.Fatal(err)
	}
	defer f.Close()
	icon, err := winres.LoadICO(f)
	if err != nil {
		log.Fatal(err)
	}

	rs := winres.ResourceSet{}
	// ID 1: the exe's icon in Explorer and on the taskbar, and the window's (launcher.iconID).
	if err := rs.SetIcon(winres.ID(1), icon); err != nil {
		log.Fatal(err)
	}
	rs.SetManifest(winres.AppManifest{DPIAwareness: winres.DPIPerMonitorV2, UseCommonControlsV6: true})
	vi := version.Info{}
	vi.SetFileVersion(*ver)
	vi.SetProductVersion(*ver)
	for k, v := range map[string]string{
		version.FileDescription: *name,
		version.ProductName:     *name,
		version.CompanyName:     "NK Flow",
	} {
		if err := vi.Set(version.LangDefault, k, v); err != nil {
			log.Fatal(err)
		}
	}
	rs.SetVersionInfo(vi)

	w, err := os.Create(*out)
	if err != nil {
		log.Fatal(err)
	}
	if err := rs.WriteObject(w, winres.ArchAMD64); err != nil {
		log.Fatal(err)
	}
	if err := w.Close(); err != nil {
		log.Fatal(err)
	}
}
