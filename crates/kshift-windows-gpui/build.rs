use std::path::PathBuf;

fn main() {
    // Embed at the final executable link, not only in the GPUI dependency.
    // SetWindowSubclass requires the Common Controls v6 activation context.
    const MANIFEST: &str = "resources/windows.manifest";
    println!("cargo:rerun-if-changed={MANIFEST}");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        let root = PathBuf::from(std::env::var_os("CARGO_MANIFEST_DIR").expect("crate directory"));
        let out = PathBuf::from(std::env::var_os("OUT_DIR").expect("build output directory"));
        let resource = out.join("windows.rc");
        // llvm-rc preprocesses this file in OUT_DIR on cross builds; use an
        // absolute path so native and cross resource compilers agree.
        let manifest = root.join(MANIFEST).display().to_string().replace('\\', "/");
        std::fs::write(
            &resource,
            format!("#pragma code_page(65001)\n1 24 \"{manifest}\"\n"),
        )
        .expect("write the application resource script");
        embed_resource::compile_for_everything(resource, embed_resource::NONE)
            .manifest_required()
            .expect("embed the Windows application manifest");
    }
}
