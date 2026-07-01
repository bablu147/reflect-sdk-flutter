import 'package:flutter/material.dart';
import 'package:reflect_sdk/reflect_sdk.dart';
void main()=>runApp(const App());
class App extends StatefulWidget{const App({super.key});@override State<App> createState()=>_S();}
class _S extends State<App>{
  @override void initState(){super.initState();_i();}
  Future<void> _i() async {
    await Reflect.initialize(const ReflectConfig(appKey:'reflb7i_13288031ac0c', companyKey:'co_live_1761e2e56989f674', signingSecret:'8990c4024a0f1ab2627aa1fc2771468f39d29024', debug:true));
    await Future.delayed(const Duration(seconds:5));
    Reflect.trackEvent('b7ios_probe'); Reflect.flush();
  }
  @override Widget build(BuildContext c)=>const MaterialApp(home:Scaffold(body:Center(child:Text('b7ios'))));
}