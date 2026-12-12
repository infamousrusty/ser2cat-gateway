# otbr-sbom.jq: the CycloneDX 1.6 document for the otbr-agent package.
# Run by tools/sbom/otbr-sbom.sh, which passes every value as a named
# argument taken from otbr/PINNED, otbr/SHA256SUMS and the build record.
# Nothing here is looked up or guessed: change a version in otbr/PINNED.
def gh($org; $name; $commit): "pkg:github/\($org)/\($name)@\($commit)";
def vcs($org; $name): [{type: "vcs", url: "https://github.com/\($org)/\($name)"}];
def lic($id): [{license: {id: $id}}];
def prop($n; $v): {name: $n, value: $v};
{
  bomFormat: "CycloneDX",
  specVersion: "1.6",
  version: 1,
  metadata: {
    timestamp: $stamp,
    tools: {components: [{type: "application", name: "wyse-radio-gateway otbr-sbom.sh", version: $repo_version}]},
    component: {
      type: "application", "bom-ref": "otbr-agent",
      name: "otbr-agent", version: $pkg_version,
      description: "OpenThread Border Router agent and ot-ctl, built by wyse-radio-gateway for wyse-usb-gw-01",
      supplier: {name: "wyse-radio-gateway (local build)"},
      purl: "pkg:generic/otbr-agent@\($pkg_version | @uri)?arch=amd64",
      hashes: [{alg: "SHA-256", content: $deb_sha}],
      licenses: lic("BSD-3-Clause"),
      properties: ([
        prop("wyse:package-file"; $deb_name),
        prop("wyse:package-sha256-checked-against-file"; ($verified | tostring)),
        prop("wyse:build:base-image"; $base_image),
        prop("wyse:build:apt-snapshot"; $snapshot)
      ] + (if $toolchain != "" then [prop("wyse:build:toolchain"; $toolchain)] else [] end)
        + (if $depends != "" then [prop("wyse:runtime-depends"; $depends)] else [] end))
    }
  },
  components: [
    {
      type: "application", "bom-ref": "ot-br-posix", name: "ot-br-posix", version: $otbr_tag,
      purl: gh("openthread"; "ot-br-posix"; $otbr), licenses: lic("BSD-3-Clause"),
      externalReferences: vcs("openthread"; "ot-br-posix"),
      properties: [prop("wyse:commit"; $otbr), prop("wyse:linkage"; "compiled in")]
    },
    {
      type: "library", "bom-ref": "openthread", name: "openthread", version: $ot,
      purl: gh("openthread"; "openthread"; $ot), licenses: lic("BSD-3-Clause"),
      externalReferences: vcs("openthread"; "openthread"),
      properties: [prop("wyse:commit"; $ot), prop("wyse:linkage"; "compiled in"),
                   prop("wyse:note"; "OpenThread has no release numbers; the version is the commit")]
    },
    {
      type: "library", "bom-ref": "mbedtls", name: "mbedtls", version: $mbed_v,
      purl: gh("Mbed-TLS"; "mbedtls"; $mbed), cpe: "cpe:2.3:a:arm:mbed_tls:\($mbed_v):*:*:*:*:*:*:*",
      licenses: [{expression: "Apache-2.0 OR GPL-2.0-or-later"}],
      externalReferences: vcs("Mbed-TLS"; "mbedtls"),
      properties: [prop("wyse:commit"; $mbed), prop("wyse:linkage"; "compiled in (bundled by OpenThread)")]
    },
    {
      type: "library", "bom-ref": "mbedtls-framework", name: "mbedtls-framework", version: $mbedfw,
      scope: "excluded",
      purl: gh("Mbed-TLS"; "mbedtls-framework"; $mbedfw),
      licenses: [{expression: "Apache-2.0 OR GPL-2.0-or-later"}],
      externalReferences: vcs("Mbed-TLS"; "mbedtls-framework"),
      properties: [prop("wyse:commit"; $mbedfw), prop("wyse:linkage"; "build scripts only; not in the binaries")]
    },
    {
      type: "library", "bom-ref": "cjson", name: "cjson", version: $cjson_v,
      purl: gh("DaveGamble"; "cJSON"; $cjson), cpe: "cpe:2.3:a:davegamble:cjson:\($cjson_v):*:*:*:*:*:*:*",
      licenses: lic("MIT"), externalReferences: vcs("DaveGamble"; "cJSON"),
      properties: [prop("wyse:commit"; $cjson), prop("wyse:linkage"; "compiled in (REST API)"),
                   prop("wyse:note"; "the commit is not a release tag; the version is the one in cJSON.h")]
    },
    {
      type: "library", "bom-ref": "cpp-httplib", name: "cpp-httplib", version: $httplib_v,
      purl: gh("yhirose"; "cpp-httplib"; $httplib), cpe: "cpe:2.3:a:yhirose:cpp-httplib:\($httplib_v):*:*:*:*:*:*:*",
      licenses: lic("MIT"), externalReferences: vcs("yhirose"; "cpp-httplib"),
      properties: [prop("wyse:commit"; $httplib), prop("wyse:linkage"; "compiled in (REST API, header only)")]
    }
  ],
  dependencies: [
    {ref: "otbr-agent", dependsOn: ["ot-br-posix"]},
    {ref: "ot-br-posix", dependsOn: ["cjson", "cpp-httplib", "openthread"]},
    {ref: "openthread", dependsOn: ["mbedtls"]},
    {ref: "mbedtls", dependsOn: ["mbedtls-framework"]}
  ]
}
