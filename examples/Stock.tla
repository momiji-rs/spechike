--------------------------- MODULE Stock ---------------------------
EXTENDS Integers
CONSTANT Guard
VARIABLES stock, orders
Init == /\ stock = 1
        /\ orders = {}
Buy(i) ==
    /\ i \notin orders
    /\ ~Guard \/ stock > 0
    /\ stock' = stock - 1
    /\ orders' = orders \cup {i}
Next == (\E i \in 1..2 : Buy(i)) \/ UNCHANGED <<stock, orders>>
Nonnegative == stock >= 0
====================================================================
