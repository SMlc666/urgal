extends UrgalSaveSandbox

## The production player only sees a failed save store. The real writer's
## sharing denial and byte preservation are covered in the SRSys suite.
var fail_suffix := ""

func write_bytes_atomic(filename: String, data: PackedByteArray) -> Error:
	if not fail_suffix.is_empty() and filename.ends_with(fail_suffix):
		return ERR_FILE_CANT_WRITE
	return super.write_bytes_atomic(filename, data)
