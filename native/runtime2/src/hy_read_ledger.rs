//! Wire format for the Hy port's SRAuthoredRead-v1.dat ledger.
use std::collections::BTreeSet;

use anyhow::{Result, ensure};
use sha2::{Digest, Sha256};

use crate::hy::text::ReadKey;

const MAGIC: &[u8; 4] = b"UHR1";
const HEADER_BYTES: usize = 8;
const DIGEST_BYTES: usize = 32;
const ENTRY_BYTES: usize = size_of::<ReadKey>();
const MAX_ENTRIES: usize = 262_144;

pub fn decode(bytes: &[u8]) -> Result<BTreeSet<ReadKey>> {
    ensure!(
        bytes.len() >= HEADER_BYTES + DIGEST_BYTES && bytes.starts_with(MAGIC),
        "invalid Hy read ledger header"
    );
    let count = u32::from_le_bytes(bytes[4..HEADER_BYTES].try_into()?) as usize;
    ensure!(
        count <= MAX_ENTRIES && bytes.len() == HEADER_BYTES + count * ENTRY_BYTES + DIGEST_BYTES,
        "invalid Hy read ledger size"
    );
    let (body, digest) = bytes.split_at(bytes.len() - DIGEST_BYTES);
    ensure!(
        Sha256::digest(body)[..] == *digest,
        "invalid Hy read ledger digest"
    );

    let mut keys = BTreeSet::new();
    for entry in body[HEADER_BYTES..].chunks_exact(ENTRY_BYTES) {
        let key: ReadKey = entry.try_into()?;
        ensure!(
            valid_key(&key) && keys.insert(key),
            "invalid Hy read ledger entry"
        );
    }
    Ok(keys)
}

pub fn encode(keys: &BTreeSet<ReadKey>) -> Result<Vec<u8>> {
    ensure!(keys.len() <= MAX_ENTRIES, "Hy read ledger is full");
    let mut bytes = Vec::with_capacity(HEADER_BYTES + keys.len() * ENTRY_BYTES + DIGEST_BYTES);
    bytes.extend_from_slice(MAGIC);
    bytes.extend_from_slice(&(keys.len() as u32).to_le_bytes());
    // The legacy writer sorts the hex representation, which has byte order.
    for key in keys {
        ensure!(valid_key(key), "invalid Hy read ledger entry");
        bytes.extend_from_slice(key);
    }
    let digest = Sha256::digest(&bytes);
    bytes.extend_from_slice(&digest);
    Ok(bytes)
}

fn valid_key(key: &ReadKey) -> bool {
    // The low 16 bits of the little-endian pair are the one-based operand.
    key[32..34] != [0, 0]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn matches_generated_legacy_wire_layout() {
        let first = [vec![1; 32], vec![2, 0, 1, 0]].concat();
        let second = [vec![2; 32], vec![1, 0, 0, 0]].concat();
        let keys = BTreeSet::from([
            second.as_slice().try_into().unwrap(),
            first.as_slice().try_into().unwrap(),
        ]);
        let bytes = encode(&keys).unwrap();
        let checksum = [
            0x8a, 0xea, 0x23, 0x00, 0x64, 0x94, 0xb2, 0x17, 0xda, 0x6f, 0x23, 0x23, 0x6d, 0x95,
            0x24, 0xea, 0x12, 0x03, 0x7e, 0xae, 0x45, 0x76, 0x6a, 0x4a, 0x7f, 0xc9, 0xd5, 0xa5,
            0xe0, 0xac, 0xa9, 0x27,
        ];
        assert_eq!(
            bytes,
            [b"UHR1\x02\0\0\0".as_slice(), &first, &second, &checksum].concat()
        );
        assert_eq!(decode(&bytes).unwrap(), keys);
    }

    #[test]
    fn rejects_malformed_checksums_and_entries() {
        let mut key = [1; ENTRY_BYTES];
        key[32] = 0;
        key[33] = 0;
        assert!(encode(&BTreeSet::from([key])).is_err());

        let good = encode(&BTreeSet::from([[1; ENTRY_BYTES]])).unwrap();
        let mut damaged = good.clone();
        damaged[HEADER_BYTES] ^= 1;
        assert!(decode(&damaged).is_err());
        assert!(decode(&good[..good.len() - 1]).is_err());

        let mut duplicate = b"UHR1\x02\0\0\0".to_vec();
        duplicate.extend_from_slice(&[1; 2 * ENTRY_BYTES]);
        duplicate.extend_from_slice(&Sha256::digest(&duplicate));
        assert!(decode(&duplicate).is_err());

        let mut invalid = b"UHR1\x01\0\0\0".to_vec();
        invalid.extend_from_slice(&key);
        invalid.extend_from_slice(&Sha256::digest(&invalid));
        assert!(decode(&invalid).is_err());
    }
}
