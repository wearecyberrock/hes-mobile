package com.assimilis.hes;

import android.os.Bundle;
import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {
    @Override
    public void onCreate(Bundle savedInstanceState) {
        registerPlugin(HesNativePlugin.class);
        super.onCreate(savedInstanceState);
    }
}
