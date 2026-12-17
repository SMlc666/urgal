import io
import stat
import unittest
from zipfile import ZipFile, ZipInfo

import stage_hy_original as stage


def table(zip_):
    root = "fixture/sr/"
    top = sorted(stage.TOP)
    names = top + [f"BGM/T{i:02}.bgm" for i in range(31)]
    names += [f"Voice/V{i:03}.PAK" for i in range(165)]
    names += [f"Song/SR01/X{i:02}.pak" for i in range(71)]
    rows = [ZipInfo(root + name) for name in names]
    rows[0].file_size = 2_459_748_800
    rows.extend(ZipInfo(f"fixture/other{i}/") for i in range(8))
    return type("CentralDirectory", (), {"infolist": lambda _: rows})(), rows


class HyStageLayout(unittest.TestCase):
    def test_tight_archive_layout(self):
        with ZipFile(io.BytesIO(), "w") as fixture:
            central, rows = table(fixture)
            self.assertEqual(len(stage.files(central)), 275)
            original = rows[8].filename
            for name in ("fixture/sr/BGM/../out.bgm", "fixture/sr/Voice/X9.bgm",
                         "fixture/sr/BGM/T01.BGM", "fixture/sr/noise.exe"):
                with self.subTest(name=name):
                    rows[8].filename = name
                    with self.assertRaisesRegex(ValueError, "source_member"):
                        stage.files(central)
            rows[8].filename = original
            rows[8].external_attr = (stat.S_IFLNK | 0o777) << 16
            with self.assertRaisesRegex(ValueError, "source_member"):
                stage.files(central)
