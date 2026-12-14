CREATE TABLE public.books (
    id integer PRIMARY KEY,
    title text NOT NULL,
    year integer NOT NULL
);
INSERT INTO public.books
SELECT n, CASE WHEN n=42 THEN 'Dune' ELSE 'Book ' || n END,
       CASE WHEN n=42 THEN 1965 ELSE 1900 + n % 125 END
FROM generate_series(1,10000) AS n;
ANALYZE public.books;
