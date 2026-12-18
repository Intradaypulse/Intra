"""Install explicit no-backup rules and remove unnecessary audio permission."""
from pathlib import Path
from xml.dom import minidom

ANDROID = "http://schemas.android.com/apk/res/android"
TOOLS = "http://schemas.android.com/tools"
XMLNS = "http://www.w3.org/2000/xmlns/"
RECORD_AUDIO = "android.permission.RECORD_AUDIO"


def configure_android_privacy(project: Path, native: Path) -> None:
    main = project / "android/app/src/main"
    manifest = main / "AndroidManifest.xml"
    document = minidom.parse(str(manifest))
    root = document.documentElement
    applications = root.getElementsByTagName("application")
    if len(applications) != 1:
        raise ValueError("Expected exactly one application in Android manifest")
    application = applications[0]

    # API 23–30 use legacy rules, API 31+ use extraction rules. Even when
    # allowBackup=false is ignored by an OEM migration tool, exclude all
    # app-owned files, preferences, signatures, and databases from transfer.
    application.setAttributeNS(ANDROID, "android:allowBackup", "false")
    application.setAttributeNS(
        ANDROID, "android:fullBackupContent", "@xml/scanlumo_backup_rules")
    application.setAttributeNS(
        ANDROID, "android:dataExtractionRules", "@xml/scanlumo_data_extraction_rules")

    # The camera plugin contributes RECORD_AUDIO transitively; the app only
    # captures still images (camera configured with enableAudio: false).
    # A manifest merger REMOVE marker, rather than deletion alone, suppresses
    # the dependency permission. It is scoped locally so the generated Flutter
    # manifest opening tag stays compatible with later CI config scripts.
    for child in list(root.childNodes):
        if (child.nodeType == child.ELEMENT_NODE and
                child.tagName in ("uses-permission", "uses-permission-sdk-23") and
                child.getAttributeNS(ANDROID, "name") == RECORD_AUDIO):
            root.removeChild(child)
    remove = document.createElement("uses-permission")
    remove.setAttributeNS(XMLNS, "xmlns:tools", TOOLS)
    remove.setAttributeNS(ANDROID, "android:name", RECORD_AUDIO)
    remove.setAttributeNS(TOOLS, "tools:node", "remove")
    root.insertBefore(remove, application)
    root.insertBefore(document.createTextNode("\n    "), application)

    # Do not let Firebase auto-initialize before Dart reads explicit consent.
    # Keep Analytics and Crashlytics disabled at the native SDK level too.
    metadata = {
        "firebase_analytics_collection_enabled": "false",
        "firebase_crashlytics_collection_enabled": "false",
        "google_analytics_default_allow_analytics_storage": "false",
        "google_analytics_default_allow_ad_storage": "false",
        "google_analytics_default_allow_ad_user_data": "false",
        "google_analytics_default_allow_ad_personalization_signals": "false",
    }
    for name, value in metadata.items():
        for child in list(application.childNodes):
            if (child.nodeType == child.ELEMENT_NODE and
                    child.tagName == "meta-data" and
                    child.getAttributeNS(ANDROID, "name") == name):
                application.removeChild(child)
        node = document.createElement("meta-data")
        node.setAttributeNS(ANDROID, "android:name", name)
        node.setAttributeNS(ANDROID, "android:value", value)
        application.appendChild(node)
    provider_name = "com.google.firebase.provider.FirebaseInitProvider"
    for child in list(application.childNodes):
        if (child.nodeType == child.ELEMENT_NODE and
                child.tagName == "provider" and
                child.getAttributeNS(ANDROID, "name") == provider_name):
            application.removeChild(child)
    provider = document.createElement("provider")
    provider.setAttributeNS(XMLNS, "xmlns:tools", TOOLS)
    provider.setAttributeNS(ANDROID, "android:name", provider_name)
    provider.setAttributeNS(TOOLS, "tools:node", "remove")
    application.appendChild(provider)

    # Retain existing generated activities, metadata, queries and permissions.
    manifest.write_text(document.toxml(), encoding="utf-8")
    rules = main / "res/xml"
    rules.mkdir(parents=True, exist_ok=True)
    for name in ("scanlumo_backup_rules.xml", "scanlumo_data_extraction_rules.xml"):
        (rules / name).write_bytes((native / name).read_bytes())


if __name__ == "__main__":
    configure_android_privacy(Path("buildapp"), Path("android_native"))
