------------------------- MODULE Refund -------------------------
EXTENDS Integers
CONSTANTS Items, MaxBalance, BoundShares
VARIABLES balances, request, index, remaining, capacity, shares
Ids == 1..Items
RECURSIVE Sum(_, _)
Sum(v, n) == IF n = 0 THEN 0 ELSE v[n] + Sum(v, n - 1)
Total == Sum(balances, Items)

Init ==
    /\ balances \in [Ids -> 0..MaxBalance]
    /\ request \in 0..Total
    /\ index = 1
    /\ shares = [i \in Ids |-> 0]
    /\ remaining = request
    /\ capacity = Total

Min(a, b) == IF a < b THEN a ELSE b
Max(a, b) == IF a > b THEN a ELSE b
Allocate ==
    /\ index \in Ids
    /\ LET room == balances[index]
           later == capacity - room
           nearest == IF Total = 0 THEN 0 ELSE (2 * request * room + Total) \div (2 * Total)
           lower == Max(0, remaining - later)
           upper == Min(remaining, room)
           share == IF BoundShares THEN Max(lower, Min(nearest, upper))
                    ELSE IF room = 0 THEN 0 ELSE IF index = Items THEN remaining ELSE nearest
       IN /\ shares' = [shares EXCEPT ![index] = share]
          /\ remaining' = remaining - share
          /\ capacity' = later
    /\ index' = index + 1
    /\ UNCHANGED <<balances, request>>

Next == Allocate \/ (index > Items /\ UNCHANGED <<balances, request, index, remaining, capacity, shares>>)
WithinBalance == \A i \in Ids : shares[i] \in 0..balances[i]
Conserved == index > Items => Sum(shares, Items) = request
=================================================================
