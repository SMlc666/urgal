// The P1 Session owns elapsed time; send only whole milliseconds not already
// delivered to the upstream host. Flooring the cumulative time retains the
// fractional remainder across arbitrarily small platform ticks.
use std::time::Duration;

pub(crate) fn delta_ms(elapsed: Duration, delivered_ms: u64) -> Option<(u64, u32)> {
    let whole = u64::try_from(elapsed.as_millis()).ok()?;
    let delta = u32::try_from(whole.checked_sub(delivered_ms)?).ok()?;
    Some((whole, delta))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fractional_ticks_do_not_lose_time() {
        let mut delivered = 0;
        let mut deltas = Vec::new();
        for us in [400, 800, 1200, 1999, 2000, 2999] {
            let (whole, delta) = delta_ms(Duration::from_micros(us), delivered).unwrap();
            delivered = whole;
            deltas.push(delta);
        }
        assert_eq!(deltas, [0, 0, 1, 0, 1, 0]);
    }

    #[test]
    fn refuses_regression_and_unrepresentable_step() {
        assert_eq!(delta_ms(Duration::from_millis(1), 2), None);
        assert_eq!(
            delta_ms(Duration::from_millis(u64::from(u32::MAX) + 1), 0),
            None
        );
        assert_eq!(delta_ms(Duration::from_secs(u64::MAX), 0), None);
    }
}
