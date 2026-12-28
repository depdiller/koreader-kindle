"""Use calibre's macOS MTP library without opening a library or scanning books."""
from io import BytesIO


def connect():
    from calibre.devices.scanner import DeviceScanner
    from calibre_extensions import libmtp

    scanner = DeviceScanner()
    scanner.scan()
    return open_kindle(scanner.devices, libmtp)


def usb_text(value):
    return value.decode("utf-8", "replace") if isinstance(value, bytes) else value or ""


def open_kindle(devices, libmtp):
    matches = [d for d in devices if d.vendor_id == 0x1949 and "kindle" in usb_text(d.product).lower()]
    if len(matches) != 1:
        raise ValueError(f"Expected one USB Kindle, found {len(matches)}")
    d = matches[0]
    device = libmtp.Device(d.busnum, d.devnum, d.vendor_id, d.product_id,
                           usb_text(d.manufacturer), usb_text(d.product), d.serial)
    stores = [s for s in device.storage_info if s.get("rw")]
    if len(stores) != 1:
        raise ValueError("Expected one writable Kindle storage")
    return Mtp(device, stores[0]["id"], libmtp.LIBMTP_FILES_AND_FOLDERS_ROOT)


def checked(result):
    if not result:
        raise OSError("No MTP response")
    data, errors = result
    if errors or not data:
        raise OSError("MTP operation failed")
    return data


class Mtp:
    def __init__(self, device, storage_id, root):
        self.device = device
        self.storage = storage_id
        self.root = root

    def metadata(self, name):
        info = self.device.get_metadata_by_name(self.storage, self.root, tuple(name.split("/")))
        return checked(info) if info is not None else None

    def parent(self, name):
        parent, leaf = name.rsplit("/", 1)
        folder = self.metadata(parent)
        if not folder or not folder["is_folder"]:
            raise OSError("Expected MTP folder: " + parent)
        return folder["id"], leaf

    def read(self, name):
        info = self.metadata(name)
        if info is None:
            return None
        return self.read_object(name, info)

    def read_object(self, name, info):
        if info["is_folder"] or info["size"] > 8 * 1024 * 1024:
            raise OSError("Unexpected MTP object: " + name)
        stream = BytesIO()
        checked(self.device.get_file(info["id"], stream))
        data = stream.getvalue()
        if info["size"] != len(data):
            raise OSError("Incomplete MTP read: " + name)
        return data

    def mkdir(self, name):
        info = self.metadata(name)
        if info:
            if not info["is_folder"]:
                raise FileExistsError(name)
            return
        parent, leaf = self.parent(name)
        checked(self.device.create_folder(self.storage, parent, leaf))

    def create(self, name, data):
        if self.metadata(name) is not None:
            raise FileExistsError(name)
        parent, leaf = self.parent(name)
        return checked(self.device.put_file(self.storage, parent, leaf, BytesIO(data), len(data)))

    def replace_menu(self, name, source, data):
        # calibre's libmtp provides no rename. Only delete the object whose
        # bytes we just inspected by ID. Leave all other files in place.
        info = self.metadata(name)
        if not info or self.read_object(name, info) != source:
            raise OSError("Menu changed before publication")
        try:
            checked(self.device.delete_object(info["id"]))
            uploaded = self.create(name, data)
            current = self.metadata(name)
            if not current or current["id"] != uploaded["id"]:
                raise OSError("Unexpected MTP menu object")
            if self.read_object(name, current) != data:
                checked(self.device.delete_object(uploaded["id"]))
                raise OSError("Failed MTP menu read-back")
        except OSError:
            # If still connected, close the gap immediately. A disconnect
            # here is recoverable on the next verified --previous run.
            if self.metadata(name) is None:
                self.create(name, source)
                if self.read(name) != source:
                    raise OSError("Failed to restore prior MTP menu")
            raise
