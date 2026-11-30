import 'package:flutter_test/flutter_test.dart';
import 'package:bharat_saathi/main.dart';
void main(){
 test('bill line total is quantity multiplied by unit price',(){expect(calculateBillLineTotal(2,50),100);expect(calculateBillLineTotal(3,40),120);});
 test('bill total sums item totals',(){expect(calculateBillTotal([100,120]),220);expect(calculateBillTotal([]),0);});
 test('customer profile keeps optional WhatsApp number',(){final c=KhataCustomer(id:'shop-1',name:'Ramesh',phone:'9876543210');expect(KhataCustomer.fromJson(c.toJson()).phone,'9876543210');expect(KhataCustomer.fromJson({'id':'p-1','name':'Friend'}).phone,'');});
}
