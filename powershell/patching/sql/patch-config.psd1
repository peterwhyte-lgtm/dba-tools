# SQL Server Auto-Patch Configuration
#
# Versions and download URLs must be kept up to date manually.
# Reference: https://learn.microsoft.com/en-us/troubleshooting/sql/releases/download-and-install-latest-updates
#
# To find the direct download URL for a CU:
#   1. Open the link above and find your SQL version
#   2. Click the KB article for the CU you want
#   3. Right-click the download button → Copy link
#   4. Paste into the Url field below

@{
    # ── Servers ───────────────────────────────────────────────────────────────
    # One or more hostnames / FQDNs. Use '.' or 'localhost' for the local machine.
    # Can be overridden at runtime: .\Invoke-SqlPatch.ps1 -Server SQL01,SQL02
    Servers = @('localhost')

    # ── Patch download folder ─────────────────────────────────────────────────
    # Root on the machine running this script. Installers are also copied here
    # on remote servers (via admin share: \\server\D$\...).
    # Folder layout: {PatchRoot}\{SqlVersion}\{CU}_{KB}\{FileName}
    # Override at runtime: .\Invoke-SqlPatch.ps1 -PatchRoot C:\Patches
    PatchRoot = 'D:\SQLPatches'

    # ── Per-version CU definitions ────────────────────────────────────────────
    # MajorVersion : SQL Server major build number (13=2016, 14=2017, 15=2019, 16=2022, 17=2025)
    # CU           : label shown in status output (e.g. 'CU27', 'SP3CU17')
    # KB           : Knowledge Base article number
    # TargetVersion: ProductVersion the patch upgrades TO — used for before/after comparison
    # Url          : direct .exe download link (paste from the Microsoft page above)
    # FileName     : installer filename saved to PatchRoot
    Patches = @{

        SQL2016 = @{
            MajorVersion  = 13
            CU            = 'SP3AZ'
            KB            = 'KB5102339'
            TargetVersion = '13.0.7095.1'
            # July 2026 security update for the SP3 Azure Connect Feature Pack, the final
            # regular 2016 update (extended support ended 2026-07-14). Direct exe URL not
            # recorded here; download via https://support.microsoft.com/help/5102339 (or
            # the Update Catalog) into the patch folder.
            Url           = ''
            FileName      = 'SQLServer2016-KB5102339-x64.exe'
        }

        SQL2017 = @{
            MajorVersion  = 14
            CU            = 'CU31GDR'
            KB            = 'KB5136062'
            TargetVersion = '14.0.3580.5'
            # CU31 (14.0.3456.2, KB5016884) is the final 2017 CU; this target is the
            # December 2026 security update on top of it. KB5050533 (14.0.3490.10) is the
            # Azure Connect Pack, a separate line, not CU31. Direct exe URL not recorded
            # here; download via https://support.microsoft.com/help/5136062 (or the
            # Update Catalog) into the patch folder.
            Url           = ''
            FileName      = 'SQLServer2017-KB5136062-x64.exe'
        }

        SQL2019 = @{
            MajorVersion  = 15
            CU            = 'CU32GDR'
            KB            = 'KB5136060'
            TargetVersion = '15.0.4520.7'
            # CU32 (15.0.4430.1, KB5054833) is the final 2019 CU; this target is the
            # December 2026 security update on top of it. Direct exe URL not recorded
            # here; download via https://support.microsoft.com/help/5136060 (or the
            # Update Catalog) into the patch folder.
            Url           = ''
            FileName      = 'SQLServer2019-KB5136060-x64.exe'
        }

        SQL2022 = @{
            MajorVersion  = 16
            CU            = 'CU28'
            KB            = 'KB5125472'
            TargetVersion = '16.0.4325.4'
            # Direct exe URL not published on the KB page; download via
            # https://support.microsoft.com/help/5125472 (or the Update Catalog) into
            # the patch folder and the script picks the file up by name.
            Url           = ''
            FileName      = 'SQLServer2022-KB5125472-x64.exe'
        }

        SQL2025 = @{
            MajorVersion  = 17
            CU            = 'CU11'
            KB            = 'KB5129223'
            TargetVersion = '17.0.5065.9'
            # Direct exe URL not published on the KB page; download via
            # https://support.microsoft.com/help/5129223 (or the Update Catalog) into
            # the patch folder and the script picks the file up by name.
            Url           = ''
            FileName      = 'SQLServer2025-KB5129223-x64.exe'
        }
    }
}
