-- Used by ci/smoke.sh only. The first statement works, the second fails: nothing may remain.
CREATE TABLE half_applied (id integer);
SELECT * FROM table_that_does_not_exist;
